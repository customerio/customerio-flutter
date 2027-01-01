package io.customer.customer_io.messaginginapp

import android.app.Activity
import io.customer.customer_io.bridge.NativeModuleBridge
import io.customer.customer_io.messaginginbox.InboxComponent
import io.customer.customer_io.messaginginbox.InboxViewTypes
import io.customer.customer_io.messaginginbox.NotificationInboxViewFactory
import io.customer.customer_io.bridge.nativeMapArgs
import io.customer.customer_io.bridge.nativeNoArgs
import io.customer.customer_io.utils.getAs
import io.customer.messaginginapp.MessagingInAppModuleConfig
import io.customer.messaginginapp.ModuleMessagingInApp
import io.customer.messaginginapp.di.inAppMessaging
import io.customer.messaginginapp.gist.data.model.InboxMessage
import io.customer.messaginginapp.gist.data.model.response.InboxMessageFactory
import io.customer.messaginginapp.inbox.NotificationInbox
import io.customer.messaginginapp.inbox.NotificationInboxUnopenedCountListener
import io.customer.messaginginapp.type.InAppEventListener
import io.customer.messaginginapp.type.InAppMessage
import io.customer.messaginginapp.type.InboxEventListener
import io.customer.sdk.CustomerIO
import io.customer.sdk.CustomerIOBuilder
import io.customer.sdk.core.di.SDKComponent
import io.customer.sdk.core.util.Logger
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.lang.ref.WeakReference

/**
 * Flutter module implementation for messaging in-app module in native SDKs. All functionality
 * linked with the module should be placed here.
 */
internal class CustomerIOInAppMessaging(
    private val pluginBinding: FlutterPlugin.FlutterPluginBinding,
) : NativeModuleBridge {
    override val flutterCommunicationChannel: MethodChannel =
        MethodChannel(pluginBinding.binaryMessenger, "customer_io_messaging_in_app")
    private val logger: Logger = SDKComponent.logger
    private val inAppMessagingModule: ModuleMessagingInApp?
        get() = runCatching { CustomerIO.instance().inAppMessaging() }.getOrNull()
    private var activity: WeakReference<Activity>? = null
    private val binaryMessenger = pluginBinding.binaryMessenger
    private val platformViewRegistry = pluginBinding.platformViewRegistry

    // Dedicated lock for inbox listener setup to avoid blocking other operations
    private val inboxListenerLock = Any()
    private val inboxChangeListener = FlutterNotificationInboxChangeListener.instance
    private var isInboxChangeListenerSetup = false

    // Unopened count listeners, one per Dart listener, keyed by the subscription ID Dart chose.
    // Each Dart listener gets its own native listener so each one receives the current count first.
    // Only touched on the main thread: Flutter delivers method calls and engine detach there, and
    // the SDK requires adding count listeners on main.
    private val unopenedCountListeners = mutableMapOf<Int, NotificationInboxUnopenedCountListener>()

    // The forwarder THIS plugin instance installed on the SDK, or null if it has none installed.
    // Compared by identity against [InstalledInboxForwarder.current] so teardown only clears a
    // forwarder that is both ours and still the one the SDK holds. A plain "did I register" boolean
    // cannot express that: the SDK keeps a single process-wide listener, so a second engine
    // registering silently replaces the first engine's forwarder while the first engine's flag stays
    // set — and its later detach would then wipe the live listener out from under the second engine.
    private var myInboxForwarder: CustomerIOInboxEventListener? = null

    /**
     * Returns NotificationInbox instance if available, null otherwise, logging error on failure.
     * Note: Notification Inbox is only available after SDK is initialized.
     */
    private fun requireInboxInstance(): NotificationInbox? {
        val inbox = inAppMessagingModule?.inbox()
        if (inbox == null) {
            logger.error(INBOX_NOT_AVAILABLE_MESSAGE)
        }
        return inbox
    }

    override fun onAttachedToEngine() {
        super.onAttachedToEngine()

        // Register the platform view factory for inline in-app messages
        platformViewRegistry.registerViewFactory(
            "customer_io_inline_in_app_message_view",
            InlineInAppMessageViewFactory(binaryMessenger)
        )

        // Register the platform view factories for the Visual Notification Inbox UI components.
        platformViewRegistry.registerViewFactory(
            InboxViewTypes.BELL,
            NotificationInboxViewFactory(binaryMessenger, InboxComponent.BELL)
        )
        platformViewRegistry.registerViewFactory(
            InboxViewTypes.VIEW,
            NotificationInboxViewFactory(binaryMessenger, InboxComponent.VIEW)
        )
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        this.activity = WeakReference(binding.activity)
    }

    override fun onDetachedFromActivityForConfigChanges() {
        onDetachedFromActivity()
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
        onAttachedToActivity(binding)
    }

    override fun onDetachedFromActivity() {
        this.activity = null
    }

    override fun onDetachedFromEngine() {
        clearInboxChangeListener()
        clearUnopenedCountListeners()
        clearInboxEventListener()
        super.onDetachedFromEngine()
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "dismissMessage" -> call.nativeNoArgs(result, ::dismissMessage)
            "pauseMessageDisplay" -> call.nativeNoArgs(result, ::pauseMessageDisplay)
            "resumeMessageDisplay" -> call.nativeNoArgs(result, ::resumeMessageDisplay)
            "setColorScheme" -> call.nativeMapArgs(result, ::setColorScheme)
            "subscribeToInboxMessages" -> setupInboxChangeListener(call, result)
            "getInboxMessages" -> getInboxMessages(call, result)
            "getInboxTotalCount" -> getInboxTotalCount(call, result)
            "getInboxUnopenedCount" -> getInboxUnopenedCount(call, result)
            "subscribeToInboxUnopenedCount" -> subscribeToInboxUnopenedCount(call, result)
            "unsubscribeFromInboxUnopenedCount" -> unsubscribeFromInboxUnopenedCount(call, result)
            "markAllInboxMessagesOpened" -> markAllInboxMessagesOpened(call, result)
            "markInboxMessageOpened" -> call.nativeMapArgs(result, ::markInboxMessageOpened)
            "markInboxMessageUnopened" -> call.nativeMapArgs(result, ::markInboxMessageUnopened)
            "markInboxMessageDeleted" -> call.nativeMapArgs(result, ::markInboxMessageDeleted)
            "trackInboxMessageClicked" -> call.nativeMapArgs(result, ::trackInboxMessageClicked)
            "registerInboxEventListener" -> registerInboxEventListener(result)
            "unregisterInboxEventListener" -> unregisterInboxEventListener(result)
            else -> super.onMethodCall(call, result)
        }
    }

    private fun dismissMessage() {
        inAppMessagingModule?.dismissMessage()
    }

    private fun pauseMessageDisplay() {
        requireInAppModule("pauseMessageDisplay")?.pauseMessageDisplay()
    }

    private fun resumeMessageDisplay() {
        requireInAppModule("resumeMessageDisplay")?.resumeMessageDisplay()
    }

    // Returns the in-app module, or null after logging that the call to [method] was ignored.
    private fun requireInAppModule(method: String): ModuleMessagingInApp? =
        inAppMessagingModule ?: run {
            logger.error(
                "In-app messaging is not available, so $method was ignored. " +
                    "Ensure CustomerIO SDK is initialized with the inApp configuration."
            )
            null
        }

    private fun setColorScheme(args: Map<String, Any>) {
        val rawValue = args.getAs<String>(COLOR_SCHEME_KEY)
        val colorScheme = colorSchemeFrom(rawValue)
        if (colorScheme == null) {
            // Leave the current scheme alone rather than resetting it to AUTO, so a bad value
            // cannot quietly undo a scheme the app set correctly earlier.
            logger.error(
                "Unrecognized in-app colorScheme '$rawValue', expected one of auto, light, dark. " +
                    "Leaving the color scheme unchanged."
            )
            return
        }

        val module = inAppMessagingModule
        if (module == null) {
            // Reachable when the host calls this before CustomerIO.initialize, or without the
            // in-app module configured. Logged rather than ignored: nothing else surfaces that
            // the scheme was never applied.
            logger.error(
                "In-app messaging is not available, so the color scheme was not applied. " +
                    "Ensure CustomerIO SDK is initialized with the inApp configuration."
            )
            return
        }
        module.setColorScheme(colorScheme)
    }

    /**
     * Registers the inbox event forwarder on the SDK while a Dart listener is set.
     * Because the Flutter MethodChannel is async we cannot round-trip a Dart bool
     * back to the SDK's calling thread, so the forwarder reports actions as
     * host-handled (returns true) which suppresses the SDK's default navigation.
     */
    private fun registerInboxEventListener(result: MethodChannel.Result) {
        val module = inAppMessagingModule ?: run {
            result.error(
                "INBOX_NOT_AVAILABLE",
                "In-app messaging module is not available. Ensure CustomerIO SDK is initialized.",
                null
            )
            return
        }
        val forwarder = CustomerIOInboxEventListener { method, args ->
            runOnMainThread {
                flutterCommunicationChannel.invokeMethod(method, args)
            }
        }
        synchronized(InstalledInboxForwarder.lock) {
            module.setInboxEventListener(forwarder)
            InstalledInboxForwarder.current = forwarder
            myInboxForwarder = forwarder
        }
        result.success(null)
    }

    /**
     * Clears the Dart-backed inbox forwarder by installing a no-op listener whose
     * [InboxEventListener.messageActionTaken] returns false, restoring the SDK's
     * default action handling. (The native API takes a non-null listener.)
     */
    private fun unregisterInboxEventListener(result: MethodChannel.Result) {
        clearInboxEventListener()
        result.success(null)
    }

    /**
     * Restores the SDK's default inbox action handling by installing the no-op listener.
     *
     * Also called on engine detach: the Dart-backed forwarder reports every action as host-handled,
     * so leaving it installed once the engine is gone would suppress the SDK's own navigation with
     * nothing on the Flutter side left to replace it.
     *
     * Clears only when this instance's forwarder is the one the SDK currently holds, which keeps two
     * cases from stepping on a working listener: an engine that never registered cannot restore
     * default handling for an engine that did, and an engine whose forwarder was already superseded
     * cannot uninstall its replacement on the way out.
     */
    private fun clearInboxEventListener() {
        synchronized(InstalledInboxForwarder.lock) {
            val mine = myInboxForwarder ?: return
            myInboxForwarder = null
            // Superseded by another engine's forwarder: that engine still owns action handling.
            if (InstalledInboxForwarder.current !== mine) {
                return
            }
            inAppMessagingModule?.setInboxEventListener(NoOpInboxEventListener)
            InstalledInboxForwarder.current = null
        }
    }

    /**
     * Adds in-app module to native Android SDK based on the configuration provided by
     * customer app.
     *
     * @param builder instance of CustomerIOBuilder to add push messaging module.
     * @param config configuration provided by customer app for in-app messaging module.
     */
    override fun configureModule(
        builder: CustomerIOBuilder,
        config: Map<String, Any>
    ) {
        // Site ID is optional with a public (pk_) key. Native in-app reads the key and region from the CustomerIO setup.
        val siteId = config.getAs<String>("siteId")
        val configBuilder = if (siteId.isNullOrBlank()) {
            MessagingInAppModuleConfig.Builder()
        } else {
            MessagingInAppModuleConfig.Builder(siteId = siteId)
        }
        val module = ModuleMessagingInApp(
            configBuilder
                .setEventListener(CustomerIOInAppEventListener { method, args ->
                    this.activity?.get()?.runOnUiThread {
                        flutterCommunicationChannel.invokeMethod(method, args)
                    }
                })
                .apply {
                    colorSchemeFrom(config)?.let { colorScheme ->
                        setColorScheme(colorScheme)
                    }
                    config.getAs<Boolean>("messageDisplayPaused")?.let(::setMessageDisplayPaused)
                    inboxAccessibilityLabelsFrom(config)?.let { labels ->
                        setNotificationInboxAccessibilityLabels(labels)
                    }
                    modalPresentationRawValueFrom(config)?.let { rawValue ->
                        val modalPresentation = modalPresentationFrom(rawValue)
                        if (modalPresentation == null) {
                            logger.error(
                                "Unrecognized in-app android.modalPresentation '$rawValue', expected " +
                                    "one of ACTIVITY, HOST_WINDOW. Keeping the default."
                            )
                        } else {
                            setModalPresentation(modalPresentation)
                        }
                    }
                }
                .build(),
        )
        builder.addCustomerIOModule(module)
    }

    /**
     * Tells the native SDK which activity is resumed. Call after the SDK is initialized: Flutter
     * initializes it after the activity has already resumed, so without this a host-window modal
     * waits for the next resume. The native call does nothing for the default presentation.
     * Never throws: a failed seed only delays the first modal to the next resume, so it must not
     * fail initialization.
     */
    internal fun seedHostActivity() {
        val currentActivity = activity?.get() ?: return
        runCatching { inAppMessagingModule?.seedHostActivity(currentActivity) }
            .onFailure { logger.debug("Could not seed the host activity for in-app modals: ${it.message}") }
    }

    /**
     * Sets up the inbox change listener to receive real-time updates.
     * This method can be called multiple times safely and will only set up the listener once.
     * Note: Inbox must be available (SDK initialized) before this can succeed.
     */
    private fun setupInboxChangeListener(call: MethodCall, result: MethodChannel.Result) {
        synchronized(inboxListenerLock) {
            // Only set up once to avoid duplicate listeners
            if (isInboxChangeListenerSetup) {
                result.success(true)
                return
            }

            val inbox = requireInboxInstance() ?: run {
                result.error("INBOX_NOT_AVAILABLE", INBOX_NOT_AVAILABLE_MESSAGE, null)
                return
            }

            inboxChangeListener.setEventEmitter(
                emitter = { data ->
                    runOnMainThread {
                        flutterCommunicationChannel.invokeMethod("inboxMessagesChanged", data)
                    }
                }
            )
            inbox.addChangeListener(inboxChangeListener)
            isInboxChangeListenerSetup = true
            logger.debug("NotificationInboxChangeListener set up successfully")
            result.success(true)
        }
    }

    private fun clearInboxChangeListener() {
        synchronized(inboxListenerLock) {
            if (!isInboxChangeListenerSetup) {
                return
            }
            requireInboxInstance()?.removeChangeListener(inboxChangeListener)
            inboxChangeListener.clearEventEmitter()
            isInboxChangeListenerSetup = false
        }
    }

    private fun getInboxMessages(call: MethodCall, result: MethodChannel.Result) {
        val inbox = requireInboxInstance() ?: run {
            result.error("INBOX_NOT_AVAILABLE", INBOX_NOT_AVAILABLE_MESSAGE, null)
            return
        }

        // Extract topic parameter if provided
        val args = call.arguments as? Map<String, Any>
        val topic = args?.get("topic") as? String

        // Fetch messages with topic filter
        // Using async callback avoids blocking main thread (prevents ANR/deadlocks)
        inbox.fetchMessages(topic) { fetchResult ->
            runOnMainThread {
                fetchResult.onSuccess { messages ->
                    result.success(messages.map { it.toMap() })
                }.onFailure { error ->
                    logger.error("Failed to get inbox messages: ${error.message}")
                    result.error("FETCH_ERROR", error.message, null)
                }
            }
        }
    }

    private fun getInboxTotalCount(call: MethodCall, result: MethodChannel.Result) {
        val inbox = requireInboxInstance() ?: run {
            result.error("INBOX_NOT_AVAILABLE", INBOX_NOT_AVAILABLE_MESSAGE, null)
            return
        }
        // The SDK calls back on its own coroutine scope; Flutter results must be sent on main.
        inbox.fetchTotalCount(call.topicArgument()) { count ->
            runOnMainThread { result.success(count) }
        }
    }

    private fun getInboxUnopenedCount(call: MethodCall, result: MethodChannel.Result) {
        val inbox = requireInboxInstance() ?: run {
            result.error("INBOX_NOT_AVAILABLE", INBOX_NOT_AVAILABLE_MESSAGE, null)
            return
        }
        inbox.fetchUnopenedCount(call.topicArgument()) { count ->
            runOnMainThread { result.success(count) }
        }
    }

    /**
     * Adds an unopened count listener for one Dart listener. The SDK calls it on main right away
     * with the current count, then only when the count changes (0 on reset or logout); each count
     * goes to Dart tagged with the listener's subscription ID.
     */
    private fun subscribeToInboxUnopenedCount(call: MethodCall, result: MethodChannel.Result) {
        val subscriptionId = call.subscriptionIdArgument() ?: run {
            result.error("INVALID_ARGUMENTS", "Missing subscriptionId", null)
            return
        }
        val inbox = requireInboxInstance() ?: run {
            result.error("INBOX_NOT_AVAILABLE", INBOX_NOT_AVAILABLE_MESSAGE, null)
            return
        }

        // Dart numbers its listeners from 0 again after a hot restart, so an ID can arrive while the
        // previous isolate's listener with that ID is still registered. Replace it rather than keep both.
        unopenedCountListeners.remove(subscriptionId)?.let(inbox::removeUnopenedCountListener)

        val listener = NotificationInboxUnopenedCountListener { count ->
            flutterCommunicationChannel.invokeMethod(
                "inboxUnopenedCountChanged",
                mapOf("subscriptionId" to subscriptionId, "count" to count)
            )
        }
        unopenedCountListeners[subscriptionId] = listener
        inbox.addUnopenedCountListener(listener, call.topicArgument())
        result.success(true)
    }

    private fun unsubscribeFromInboxUnopenedCount(call: MethodCall, result: MethodChannel.Result) {
        call.subscriptionIdArgument()
            ?.let(unopenedCountListeners::remove)
            ?.let { listener -> inAppMessagingModule?.inbox()?.removeUnopenedCountListener(listener) }
        result.success(true)
    }

    private fun clearUnopenedCountListeners() {
        val inbox = inAppMessagingModule?.inbox()
        unopenedCountListeners.values.forEach { inbox?.removeUnopenedCountListener(it) }
        unopenedCountListeners.clear()
    }

    /**
     * The SDK updates local state before returning, so counts read after the Dart future completes
     * are current. Each message goes through the SDK's per-message opened path (server update and
     * opened metric), which finishes in the background.
     */
    private fun markAllInboxMessagesOpened(call: MethodCall, result: MethodChannel.Result) {
        val inbox = requireInboxInstance() ?: run {
            result.error("INBOX_NOT_AVAILABLE", INBOX_NOT_AVAILABLE_MESSAGE, null)
            return
        }
        inbox.markAllMessagesOpened(call.topicArgument())
        result.success(true)
    }

    private fun MethodCall.topicArgument(): String? = (arguments as? Map<*, *>)?.get("topic") as? String

    // Dart sends small ints as Integer and larger ones as Long.
    private fun MethodCall.subscriptionIdArgument(): Int? =
        ((arguments as? Map<*, *>)?.get("subscriptionId") as? Number)?.toInt()

    private fun markInboxMessageOpened(params: Map<String, Any>) {
        val message = params.getAs<Map<String, Any>>("message")

        performInboxMessageAction(message) { inbox, inboxMessage ->
            inbox.markMessageOpened(inboxMessage)
        }
    }

    private fun markInboxMessageUnopened(params: Map<String, Any>) {
        val message = params.getAs<Map<String, Any>>("message")

        performInboxMessageAction(message) { inbox, inboxMessage ->
            inbox.markMessageUnopened(inboxMessage)
        }
    }

    private fun markInboxMessageDeleted(params: Map<String, Any>) {
        val message = params.getAs<Map<String, Any>>("message")

        performInboxMessageAction(message) { inbox, inboxMessage ->
            inbox.markMessageDeleted(inboxMessage)
        }
    }

    private fun trackInboxMessageClicked(params: Map<String, Any>) {
        val message = params.getAs<Map<String, Any>>("message")
        val actionName = params.getAs<String>("actionName")

        performInboxMessageAction(message) { inbox, inboxMessage ->
            inbox.trackMessageClicked(inboxMessage, actionName)
        }
    }

    /**
     * Runs block on main/UI thread. Uses activity's runOnUiThread if available,
     * otherwise falls back to Handler(Looper.getMainLooper()).post
     */
    private fun runOnMainThread(block: () -> Unit) {
        val currentActivity = activity?.get()
        if (currentActivity != null) {
            currentActivity.runOnUiThread(block)
        } else {
            // Activity is null - use main looper directly
            android.os.Handler(android.os.Looper.getMainLooper()).post(block)
        }
    }

    /**
     * Helper to validate inbox instance and message data before performing a message action.
     * Throws exceptions if inbox is unavailable or message data is invalid.
     */
    private fun performInboxMessageAction(
        message: Map<String, Any>?,
        action: (NotificationInbox, InboxMessage) -> Unit,
    ) {
        val inbox = requireInboxInstance()
            ?: throw IllegalStateException(INBOX_NOT_AVAILABLE_MESSAGE)
        val inboxMessage = message?.let { InboxMessageFactory.fromMap(it) }
            ?: throw IllegalArgumentException("Invalid message data: $message")
        action(inbox, inboxMessage)
    }
}

class CustomerIOInAppEventListener(private val invokeMethod: (String, Any?) -> Unit) :
    InAppEventListener {
    override fun errorWithMessage(message: InAppMessage) {
        invokeMethod(
            "errorWithMessage", mapOf(
                "messageId" to message.messageId, "deliveryId" to message.deliveryId
            )
        )
    }

    override fun messageActionTaken(
        message: InAppMessage, actionValue: String, actionName: String
    ) {
        invokeMethod(
            "messageActionTaken", mapOf(
                "messageId" to message.messageId,
                "deliveryId" to message.deliveryId,
                "actionValue" to actionValue,
                "actionName" to actionName
            )
        )
    }

    override fun messageDismissed(message: InAppMessage) {
        invokeMethod(
            "messageDismissed", mapOf(
                "messageId" to message.messageId, "deliveryId" to message.deliveryId
            )
        )
    }

    override fun messageShown(message: InAppMessage) {
        invokeMethod(
            "messageShown", mapOf(
                "messageId" to message.messageId, "deliveryId" to message.deliveryId
            )
        )
    }
}

/**
 * Forwards Visual Notification Inbox events to Flutter. Registered on the SDK only while a Dart
 * listener is set. `messageActionTaken` forwards fire-and-forget and returns true (host-handled) so
 * the SDK suppresses its default navigation while the Flutter host owns action handling.
 * Uses distinct method names so they don't collide with the in-app callbacks on the shared channel.
 */
class CustomerIOInboxEventListener(private val invokeMethod: (String, Any?) -> Unit) :
    InboxEventListener {
    override fun messageActionTaken(
        message: InboxMessage, actionName: String, actionValue: String
    ): Boolean {
        invokeMethod(
            "inboxMessageActionTaken", mapOf(
                "message" to message.toMap(),
                "actionName" to actionName,
                "actionValue" to actionValue
            )
        )
        // Host (Flutter) owns action handling while a listener is registered.
        return true
    }

    override fun messageShown(message: InboxMessage) {
        invokeMethod("inboxMessageShown", mapOf("message" to message.toMap()))
    }

    override fun messageOpened(message: InboxMessage) {
        invokeMethod("inboxMessageOpened", mapOf("message" to message.toMap()))
    }

    override fun messageDismissed(message: InboxMessage) {
        invokeMethod("inboxMessageDismissed", mapOf("message" to message.toMap()))
    }
}

private const val INBOX_NOT_AVAILABLE_MESSAGE =
    "Notification Inbox is not available. Ensure CustomerIO SDK is initialized."

/**
 * Process-wide record of the inbox forwarder currently installed on the SDK, or null when the SDK
 * has its own default action handling.
 *
 * Deliberately file-scoped rather than per-plugin-instance state: `ModuleMessagingInApp` holds one
 * listener for the whole process, so ownership of that single slot has to be tracked somewhere every
 * Flutter engine can see. The SDK exposes only a setter — there is no way to ask it which listener
 * is installed — so the wrapper keeps the record itself.
 *
 * [lock] guards both the record and the SDK setter call, since engines can register from different
 * threads. [current] holds the forwarder strongly, and the forwarder in turn captures the plugin
 * instance that created it — but that is the retention the SDK already creates by holding the
 * listener itself, and engine detach clears this record, so it adds no lifetime of its own.
 */
private object InstalledInboxForwarder {
    val lock = Any()
    var current: CustomerIOInboxEventListener? = null
}

/**
 * No-op inbox listener used to clear the Dart forwarder. Returning false from
 * [messageActionTaken] restores the SDK's default action handling.
 */
private object NoOpInboxEventListener : InboxEventListener {
    override fun messageActionTaken(
        message: InboxMessage, actionName: String, actionValue: String
    ): Boolean = false
}
