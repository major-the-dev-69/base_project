import AVFoundation
import Contacts
import CoreBluetooth
import CoreLocation
import EventKit
import Flutter
import Network
import Photos
import UIKit
import UserNotifications
import flutter_local_notifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate,
  CLLocationManagerDelegate, CBCentralManagerDelegate
{
  private let connectivityChannelName = "com.go.services/connectivity"
  private let permissionsChannelName = "com.go.services/permissions"
  private let probeURLString = "https://clients3.google.com/generate_204"
  private let slowLatencyThresholdMs = 1500
  private let probeTimeoutSeconds: TimeInterval = 4.0

  private var connectivityChannel: FlutterMethodChannel?
  private var permissionsChannel: FlutterMethodChannel?

  // Connectivity monitoring state
  private var pathMonitor: NWPathMonitor?
  private let monitorQueue = DispatchQueue(label: "com.go.services.connectivity")
  private var latestPath: NWPath?
  private var isMonitoringConnectivity = false
  private var probeGeneration = 0
  private let generationLock = NSLock()

  // Permission request state
  private var locationManager: CLLocationManager?
  private var pendingLocationCompletion: ((String) -> Void)?
  private var pendingLocationAlways = false

  private var bluetoothManager: CBCentralManager?
  private var pendingBluetoothCompletion: ((String) -> Void)?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    UNUserNotificationCenter.current().delegate = self as? UNUserNotificationCenterDelegate
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    FlutterLocalNotificationsPlugin.setPluginRegistrantCallback { (registry) in
      GeneratedPluginRegistrant.register(with: registry)
    }
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    let messenger = engineBridge.applicationRegistrar.messenger()

    connectivityChannel = FlutterMethodChannel(
      name: connectivityChannelName,
      binaryMessenger: messenger
    )
    connectivityChannel?.setMethodCallHandler { [weak self] call, result in
      self?.handleConnectivityCall(call, result: result)
    }

    permissionsChannel = FlutterMethodChannel(
      name: permissionsChannelName,
      binaryMessenger: messenger
    )
    permissionsChannel?.setMethodCallHandler { [weak self] call, result in
      self?.handlePermissionCall(call, result: result)
    }
  }

  deinit {
    stopConnectivityMonitoring()
  }

  // MARK: - Connectivity Monitor (MethodChannel)

  private func handleConnectivityCall(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "checkConnectivity":
      evaluateConnectivity(path: latestPath) { payload in
        result(payload)
      }

    case "startMonitoring":
      startConnectivityMonitoring()
      result(true)

    case "stopMonitoring":
      stopConnectivityMonitoring()
      result(true)

    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func startConnectivityMonitoring() {
    if isMonitoringConnectivity { return }
    let monitor = NWPathMonitor()
    pathMonitor = monitor
    isMonitoringConnectivity = true

    monitor.pathUpdateHandler = { [weak self] path in
      guard let self = self else { return }
      self.latestPath = path
      self.evaluateConnectivity(path: path) { payload in
        self.connectivityChannel?.invokeMethod("onConnectivityChanged", arguments: payload)
      }
    }
    monitor.start(queue: monitorQueue)
  }

  private func stopConnectivityMonitoring() {
    if !isMonitoringConnectivity { return }
    pathMonitor?.cancel()
    pathMonitor = nil
    latestPath = nil
    isMonitoringConnectivity = false
    _ = nextProbeGeneration()
  }

  private func nextProbeGeneration() -> Int {
    generationLock.lock()
    defer { generationLock.unlock() }
    probeGeneration += 1
    return probeGeneration
  }

  private func currentProbeGeneration() -> Int {
    generationLock.lock()
    defer { generationLock.unlock() }
    return probeGeneration
  }

  private func evaluateConnectivity(
    path: NWPath?,
    completion: @escaping ([String: Any?]) -> Void
  ) {
    if let path = path {
      if path.status != .satisfied {
        _ = nextProbeGeneration()
        DispatchQueue.main.async {
          completion([
            "status": "offline",
            "type": "none",
            "latencyMs": nil,
            "downstreamKbps": nil,
          ])
        }
        return
      }
    }

    let type = resolveNetworkType(path)
    let isConstrained = path?.isConstrained ?? false
    let generation = nextProbeGeneration()

    measureReachabilityLatencyMs { [weak self] latencyMs in
      guard let self = self else { return }
      if generation != self.currentProbeGeneration() {
        return
      }

      let status: String
      if let latency = latencyMs {
        if isConstrained || latency > self.slowLatencyThresholdMs {
          status = "slow"
        } else {
          status = "online"
        }
      } else {
        status = "offline"
      }

      DispatchQueue.main.async {
        completion([
          "status": status,
          "type": latencyMs == nil ? "none" : type,
          "latencyMs": latencyMs,
          "downstreamKbps": nil,
        ])
      }
    }
  }

  private func resolveNetworkType(_ path: NWPath?) -> String {
    guard let path = path else { return "other" }
    if path.usesInterfaceType(.wifi) { return "wifi" }
    if path.usesInterfaceType(.cellular) { return "cellular" }
    if path.usesInterfaceType(.wiredEthernet) { return "ethernet" }
    if path.status == .satisfied { return "other" }
    return "none"
  }

  private func measureReachabilityLatencyMs(completion: @escaping (Int?) -> Void) {
    guard let url = URL(string: probeURLString) else {
      completion(nil)
      return
    }

    var request = URLRequest(url: url)
    request.httpMethod = "HEAD"
    request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
    request.timeoutInterval = probeTimeoutSeconds
    request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")

    let config = URLSessionConfiguration.ephemeral
    config.timeoutIntervalForRequest = probeTimeoutSeconds
    config.timeoutIntervalForResource = probeTimeoutSeconds
    config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData

    let session = URLSession(configuration: config)
    let start = Date()
    let task = session.dataTask(with: request) { _, response, error in
      defer { session.finishTasksAndInvalidate() }
      if error != nil {
        completion(nil)
        return
      }
      if let httpResponse = response as? HTTPURLResponse,
        (200...399).contains(httpResponse.statusCode)
      {
        let elapsedMs = Int(Date().timeIntervalSince(start) * 1000.0)
        completion(elapsedMs)
      } else {
        completion(nil)
      }
    }
    task.resume()
  }

  // MARK: - Permission Handler (MethodChannel)

  private func handlePermissionCall(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "checkStatus":
      guard
        let args = call.arguments as? [String: Any],
        let permission = args["permission"] as? String
      else {
        result(
          FlutterError(code: "INVALID_ARGS", message: "Missing 'permission' argument.", details: nil)
        )
        return
      }
      checkPermissionStatus(permission) { status in
        DispatchQueue.main.async { result(status) }
      }

    case "requestPermission":
      guard
        let args = call.arguments as? [String: Any],
        let permission = args["permission"] as? String
      else {
        result(
          FlutterError(code: "INVALID_ARGS", message: "Missing 'permission' argument.", details: nil)
        )
        return
      }
      requestPermission(permission) { status in
        DispatchQueue.main.async { result(status) }
      }

    case "requestMultiple":
      guard
        let args = call.arguments as? [String: Any],
        let permissions = args["permissions"] as? [String]
      else {
        result(
          FlutterError(
            code: "INVALID_ARGS",
            message: "Missing 'permissions' argument.",
            details: nil
          )
        )
        return
      }
      requestMultiplePermissions(permissions, index: 0, collected: [:]) { statuses in
        DispatchQueue.main.async { result(statuses) }
      }

    case "openAppSettings":
      openAppSettings { opened in
        DispatchQueue.main.async { result(opened) }
      }

    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func requestMultiplePermissions(
    _ permissions: [String],
    index: Int,
    collected: [String: String],
    completion: @escaping ([String: String]) -> Void
  ) {
    if index >= permissions.count {
      completion(collected)
      return
    }
    let current = permissions[index]
    requestPermission(current) { [weak self] status in
      guard let self = self else {
        completion(collected)
        return
      }
      var updated = collected
      updated[current] = status
      self.requestMultiplePermissions(
        permissions,
        index: index + 1,
        collected: updated,
        completion: completion
      )
    }
  }

  private func checkPermissionStatus(_ permission: String, completion: @escaping (String) -> Void) {
    switch permission {
    case "camera":
      completion(mapAVStatus(AVCaptureDevice.authorizationStatus(for: .video)))

    case "microphone":
      completion(mapAVStatus(AVCaptureDevice.authorizationStatus(for: .audio)))

    case "photos":
      completion(mapPhotoStatus(PHPhotoLibrary.authorizationStatus(for: .readWrite)))

    case "location", "locationAlways":
      let status = (locationManager ?? CLLocationManager()).authorizationStatus
      completion(mapLocationStatus(status, always: permission == "locationAlways"))

    case "notifications":
      UNUserNotificationCenter.current().getNotificationSettings { settings in
        switch settings.authorizationStatus {
        case .authorized, .ephemeral:
          completion("granted")
        case .provisional:
          completion("limited")
        case .denied:
          completion("permanentlyDenied")
        case .notDetermined:
          completion("denied")
        @unknown default:
          completion("denied")
        }
      }

    case "contacts":
      completion(mapContactsStatus(CNContactStore.authorizationStatus(for: .contacts)))

    case "calendar":
      completion(mapEventStatus(EKEventStore.authorizationStatus(for: .event)))

    case "bluetooth", "bluetoothScan", "bluetoothConnect":
      completion(mapBluetoothStatus(CBManager.authorization))

    case "storage", "phone":
      completion("unavailable")

    default:
      completion("unavailable")
    }
  }

  private func requestPermission(_ permission: String, completion: @escaping (String) -> Void) {
    switch permission {
    case "camera":
      let current = AVCaptureDevice.authorizationStatus(for: .video)
      guard current == .notDetermined else {
        completion(mapAVStatus(current))
        return
      }
      AVCaptureDevice.requestAccess(for: .video) { granted in
        completion(granted ? "granted" : "permanentlyDenied")
      }

    case "microphone":
      let current = AVCaptureDevice.authorizationStatus(for: .audio)
      guard current == .notDetermined else {
        completion(mapAVStatus(current))
        return
      }
      AVCaptureDevice.requestAccess(for: .audio) { granted in
        completion(granted ? "granted" : "permanentlyDenied")
      }

    case "photos":
      let current = PHPhotoLibrary.authorizationStatus(for: .readWrite)
      guard current == .notDetermined else {
        completion(mapPhotoStatus(current))
        return
      }
      PHPhotoLibrary.requestAuthorization(for: .readWrite) { [weak self] status in
        completion(self?.mapPhotoStatus(status) ?? "denied")
      }

    case "location", "locationAlways":
      let isAlways = permission == "locationAlways"
      let manager = locationManager ?? CLLocationManager()
      manager.delegate = self
      locationManager = manager
      let current = manager.authorizationStatus

      if current == .denied || current == .restricted {
        completion(mapLocationStatus(current, always: isAlways))
        return
      }
      if isAlways && current == .authorizedAlways {
        completion("granted")
        return
      }
      if !isAlways && (current == .authorizedWhenInUse || current == .authorizedAlways) {
        completion("granted")
        return
      }

      pendingLocationCompletion = completion
      pendingLocationAlways = isAlways
      if isAlways {
        manager.requestAlwaysAuthorization()
      } else {
        manager.requestWhenInUseAuthorization()
      }

    case "notifications":
      UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound]) {
        granted, _ in
        if granted {
          completion("granted")
        } else {
          UNUserNotificationCenter.current().getNotificationSettings { settings in
            completion(settings.authorizationStatus == .denied ? "permanentlyDenied" : "denied")
          }
        }
      }

    case "contacts":
      let current = CNContactStore.authorizationStatus(for: .contacts)
      guard current == .notDetermined else {
        completion(mapContactsStatus(current))
        return
      }
      CNContactStore().requestAccess(for: .contacts) { granted, _ in
        completion(granted ? "granted" : "permanentlyDenied")
      }

    case "calendar":
      let current = EKEventStore.authorizationStatus(for: .event)
      guard current == .notDetermined else {
        completion(mapEventStatus(current))
        return
      }
      let store = EKEventStore()
      if #available(iOS 17.0, *) {
        store.requestFullAccessToEvents { granted, _ in
          completion(granted ? "granted" : "permanentlyDenied")
        }
      } else {
        store.requestAccess(to: .event) { granted, _ in
          completion(granted ? "granted" : "permanentlyDenied")
        }
      }

    case "bluetooth", "bluetoothScan", "bluetoothConnect":
      let current = CBManager.authorization
      guard current == .notDetermined else {
        completion(mapBluetoothStatus(current))
        return
      }
      pendingBluetoothCompletion = completion
      bluetoothManager = CBCentralManager(delegate: self, queue: nil)

    case "storage", "phone":
      completion("unavailable")

    default:
      completion("unavailable")
    }
  }

  // MARK: - CLLocationManagerDelegate

  func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    let status = manager.authorizationStatus
    guard status != .notDetermined, let completion = pendingLocationCompletion else { return }
    let always = pendingLocationAlways
    pendingLocationCompletion = nil
    pendingLocationAlways = false
    completion(mapLocationStatus(status, always: always))
  }

  // MARK: - CBCentralManagerDelegate

  func centralManagerDidUpdateState(_ central: CBCentralManager) {
    let status = CBManager.authorization
    guard status != .notDetermined, let completion = pendingBluetoothCompletion else { return }
    pendingBluetoothCompletion = nil
    bluetoothManager = nil
    completion(mapBluetoothStatus(status))
  }

  // MARK: - Status Mappers

  private func mapAVStatus(_ status: AVAuthorizationStatus) -> String {
    switch status {
    case .authorized: return "granted"
    case .notDetermined: return "denied"
    case .denied: return "permanentlyDenied"
    case .restricted: return "restricted"
    @unknown default: return "denied"
    }
  }

  private func mapPhotoStatus(_ status: PHAuthorizationStatus) -> String {
    switch status {
    case .authorized: return "granted"
    case .limited: return "limited"
    case .notDetermined: return "denied"
    case .denied: return "permanentlyDenied"
    case .restricted: return "restricted"
    @unknown default: return "denied"
    }
  }

  private func mapLocationStatus(_ status: CLAuthorizationStatus, always: Bool) -> String {
    switch status {
    case .authorizedAlways:
      return "granted"
    case .authorizedWhenInUse:
      return always ? "denied" : "granted"
    case .notDetermined:
      return "denied"
    case .denied:
      return "permanentlyDenied"
    case .restricted:
      return "restricted"
    @unknown default:
      return "denied"
    }
  }

  private func mapContactsStatus(_ status: CNAuthorizationStatus) -> String {
    if #available(iOS 18.0, *), status == .limited {
      return "limited"
    }
    switch status {
    case .authorized: return "granted"
    case .notDetermined: return "denied"
    case .denied: return "permanentlyDenied"
    case .restricted: return "restricted"
    @unknown default: return "denied"
    }
  }

  private func mapEventStatus(_ status: EKAuthorizationStatus) -> String {
    if #available(iOS 17.0, *) {
      switch status {
      case .fullAccess: return "granted"
      case .writeOnly: return "limited"
      case .notDetermined: return "denied"
      case .denied: return "permanentlyDenied"
      case .restricted: return "restricted"
      @unknown default: return "denied"
      }
    }
    switch status {
    case .authorized: return "granted"
    case .notDetermined: return "denied"
    case .denied: return "permanentlyDenied"
    case .restricted: return "restricted"
    @unknown default: return "denied"
    }
  }

  private func mapBluetoothStatus(_ status: CBManagerAuthorization) -> String {
    switch status {
    case .allowedAlways: return "granted"
    case .notDetermined: return "denied"
    case .denied: return "permanentlyDenied"
    case .restricted: return "restricted"
    @unknown default: return "denied"
    }
  }

  private func openAppSettings(completion: @escaping (Bool) -> Void) {
    guard let url = URL(string: UIApplication.openSettingsURLString),
      UIApplication.shared.canOpenURL(url)
    else {
      completion(false)
      return
    }
    UIApplication.shared.open(url, options: [:]) { success in
      completion(success)
    }
  }
}
