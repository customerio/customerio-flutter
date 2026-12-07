#!/usr/bin/env dart

import 'dart:io';
import 'dart:convert';

/// Filters dart_apitool JSON output to show only classes and methods
/// Usage: `dart run filter_api.dart <input_file>`
void main(List<String> arguments) async {
  if (arguments.isEmpty) {
    stderr.writeln('Usage: dart run filter_api.dart <input_file>');
    exit(1);
  }

  final inputFile = arguments[0];

  if (!await File(inputFile).exists()) {
    stderr.writeln('Error: File $inputFile not found');
    exit(1);
  }

  final content = await File(inputFile).readAsString();
  final data = jsonDecode(content) as Map<String, dynamic>;

  final classes = filterAPI(data);
  if (classes.isEmpty) {
    stderr.writeln('Error: extracted API contains no public classes');
    exit(1);
  }

  stdout.writeln(generateSummary(classes));
}

List<Map<String, dynamic>> filterAPI(Map<String, dynamic> data) {
  final packageApi = data['packageApi'] as Map<String, dynamic>;
  final interfaces = packageApi['interfaceDeclarations'] as List<dynamic>;
  final sortedInterfaces = List<dynamic>.from(interfaces)
    ..sort((a, b) {
      final classA = a as Map<String, dynamic>;
      final classB = b as Map<String, dynamic>;
      final byName = (classA['name'] as String).compareTo(
        classB['name'] as String,
      );
      if (byName != 0) return byName;
      return ((classA['relativePath'] as String?) ?? 'unknown').compareTo(
        (classB['relativePath'] as String?) ?? 'unknown',
      );
    });

  final filteredClasses = <Map<String, dynamic>>[];

  for (final interface in sortedInterfaces) {
    final cls = interface as Map<String, dynamic>;

    // Extract basic class info
    final classInfo = <String, dynamic>{
      'name': cls['name'],
    };

    // Extract methods
    final executables = cls['executableDeclarations'] as List<dynamic>? ?? [];
    final methods = <Map<String, dynamic>>[];

    for (final executable in executables) {
      final exec = executable as Map<String, dynamic>;

      // Skip if deprecated (unless we want to see them)
      if (exec['isDeprecated'] == true) continue;

      final method = {
        'name': exec['name'],
        'returnType': exec['returnTypeName'],
        'type': exec['type'], // constructor, method, etc.
        'isStatic': exec['isStatic'],
        'parameters':
            _extractParameters(exec['parameters'] as List<dynamic>? ?? []),
      };

      methods.add(method);
    }

    // Extract properties/fields
    final fields = cls['fieldDeclarations'] as List<dynamic>? ?? [];
    final properties = <Map<String, dynamic>>[];

    for (final field in fields) {
      final fld = field as Map<String, dynamic>;

      if (fld['isDeprecated'] == true) continue;

      final property = {
        'name': fld['name'],
        'type': fld['typeName'],
        'isStatic': fld['isStatic'],
        'isWriteable': fld['isWriteable'],
      };

      properties.add(property);
    }

    classInfo['methods'] = methods;
    classInfo['properties'] = properties;

    filteredClasses.add(classInfo);
  }

  return filteredClasses;
}

List<String> _extractParameters(List<dynamic> parameters) {
  return parameters.map((param) {
    final p = param as Map<String, dynamic>;
    final name = p['name'];
    final type = p['typeName']; // Keep original Dart type
    final isRequired = p['isRequired'] == true;
    final isNamed = p['isNamed'] == true;

    if (isNamed) {
      return isRequired ? 'required $type $name' : '$type $name';
    } else {
      return '$type $name';
    }
  }).toList();
}

String generateSummary(List<Map<String, dynamic>> classes) {
  final buffer = StringBuffer();

  // filterAPI returns classes in a deterministic name and full-source-path
  // order.
  for (final clsMap in classes) {
    final methods = clsMap['methods'] as List<dynamic>;
    final properties = clsMap['properties'] as List<dynamic>;

    // Generate class declaration - keep original class name exactly
    final className = clsMap['name'];
    buffer.writeln('public final class $className {');

    // Handle constructors - keep original constructor names and types
    final constructors =
        methods.where((m) => m['type'] == 'constructor').toList();
    // Sort constructors alphabetically
    constructors
        .sort((a, b) => (a['name'] as String).compareTo(b['name'] as String));
    for (final constructor in constructors) {
      final constructorName = constructor['name'];
      final returnType = constructor['returnType'];
      final params = constructor['parameters'] as List<String>;
      final isStatic = constructor['isStatic'] == true;

      buffer.writeln(_formatMethodOriginal(
          constructorName, returnType, params, false,
          isStatic: isStatic));
    }

    // Handle regular methods - keep original method names and types
    final nonConstructors =
        methods.where((m) => m['type'] != 'constructor').toList();
    // Sort methods alphabetically
    nonConstructors
        .sort((a, b) => (a['name'] as String).compareTo(b['name'] as String));
    for (final method in nonConstructors) {
      final methodName = method['name'];
      final returnType = method['returnType']; // Keep original type
      final params = method['parameters'] as List<String>;
      final isStatic = method['isStatic'] == true;
      final isAsync = returnType.contains('Future');

      buffer.writeln(_formatMethodOriginal(
          methodName, returnType, params, isAsync,
          isStatic: isStatic));
    }

    // Handle properties - keep original property names and types
    // Sort properties alphabetically
    final sortedProperties = List<dynamic>.from(properties);
    sortedProperties
        .sort((a, b) => (a['name'] as String).compareTo(b['name'] as String));
    for (final property in sortedProperties) {
      final propName = property['name'];
      final propType = property['type']; // Keep original type
      final isStatic = property['isStatic'] == true;
      final isWriteable = property['isWriteable'] == true;

      // Show property as simple field declaration
      final staticMark = isStatic ? 'static ' : '';
      final accessType = isWriteable ? 'var' : 'val';
      buffer.writeln('\t${staticMark}public $accessType $propName: $propType;');
    }

    buffer.writeln('}');
    buffer.writeln('');
  }

  return buffer.toString();
}

String _formatMethodOriginal(
    String methodName, String returnType, List<String> params, bool isAsync,
    {bool isStatic = false}) {
  final buffer = StringBuffer();

  // Add static modifier if needed (static comes before public)
  final staticPrefix = isStatic ? 'static ' : '';

  // Keep original return type exactly as-is
  final hasReturnType = returnType != 'void';
  final returnTypeSuffix = hasReturnType ? ': $returnType' : '';

  // Start method declaration
  if (params.isEmpty) {
    // No parameters
    final asyncSuffix = isAsync ? ' async' : '';
    buffer.write(
        '\t${staticPrefix}public fun $methodName()$returnTypeSuffix$asyncSuffix;');
  } else if (params.length == 1 && params[0].length < 50) {
    // Single short parameter
    final asyncSuffix = isAsync ? ' async' : '';
    buffer.write(
        '\t${staticPrefix}public fun $methodName(${params[0]})$returnTypeSuffix$asyncSuffix;');
  } else {
    // Multiple parameters or long parameters - format on multiple lines
    buffer.write('\t${staticPrefix}public fun $methodName(');
    for (int i = 0; i < params.length; i++) {
      if (i == 0) {
        buffer.writeln('');
        buffer.write('\t\t${params[i]}');
      } else {
        buffer.writeln(',');
        buffer.write('\t\t${params[i]}');
      }
    }
    final asyncSuffix = isAsync ? ' async' : '';
    buffer.write('\n\t)$returnTypeSuffix$asyncSuffix;');
  }

  return buffer.toString();
}
