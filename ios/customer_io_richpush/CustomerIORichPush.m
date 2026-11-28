// CocoaPods creates an Xcode target only for a pod with sources. customer_io_richpush exists to link customerio-ios's
// push module into a Notification Service Extension (cocoapods_swift_packages.rb adds the Swift package to this
// target), so this file adds nothing else.
#import <Foundation/Foundation.h>

NSString *const CustomerIORichPushPod = @"customer_io_richpush";
