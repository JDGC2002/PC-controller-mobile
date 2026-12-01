import Darwin
import Flutter
import Network
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let discovery = PcDiscovery()

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let messenger = engineBridge.applicationRegistrar.messenger()
    FlutterEventChannel(name: "pc_controller/events", binaryMessenger: messenger)
      .setStreamHandler(discovery)
    FlutterMethodChannel(name: "pc_controller/platform", binaryMessenger: messenger)
      .setMethodCallHandler { [weak self] call, result in
        switch call.method {
        case "discover":
          self?.discovery.start()
          result(nil)
        case "stopDiscovery":
          self?.discovery.stop()
          result(nil)
        default:
          result(FlutterMethodNotImplemented)
        }
      }
  }
}

private final class PcDiscovery: NSObject, FlutterStreamHandler, NetServiceBrowserDelegate,
  NetServiceDelegate
{
  private var sink: FlutterEventSink?
  private var browser: NetServiceBrowser?
  private var services: [String: NetService] = [:]
  private var pathMonitor: NWPathMonitor?
  private var previousPath: NWPath?

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink)
    -> FlutterError?
  {
    sink = events
    let monitor = NWPathMonitor()
    pathMonitor = monitor
    monitor.pathUpdateHandler = { [weak self, weak monitor] path in
      guard let self, let monitor, self.pathMonitor === monitor else { return }
      if let previous = self.previousPath, previous != path {
        self.sink?(["type": "network"])
      }
      self.previousPath = path
    }
    monitor.start(queue: .main)
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    stop()
    pathMonitor?.cancel()
    pathMonitor = nil
    previousPath = nil
    sink = nil
    return nil
  }

  func start() {
    guard browser == nil else { return }
    let search = NetServiceBrowser()
    search.delegate = self
    browser = search
    search.searchForServices(ofType: "_pccontroller._tcp.", inDomain: "local.")
  }

  func stop() {
    browser?.delegate = nil
    browser?.stop()
    browser = nil
    for service in services.values {
      service.delegate = nil
      service.stop()
    }
    services.removeAll()
  }

  func netServiceBrowser(_ browser: NetServiceBrowser, didNotSearch error: [String: NSNumber]) {
    guard self.browser === browser else { return }
    stop()
    sink?(["type": "discoveryError"])
  }

  func netServiceBrowser(
    _ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool
  ) {
    guard self.browser === browser, services[service.name] == nil else { return }
    services[service.name] = service
    service.delegate = self
    service.resolve(withTimeout: 5)
  }

  func netServiceBrowser(
    _ browser: NetServiceBrowser, didRemove service: NetService, moreComing: Bool
  ) {
    guard self.browser === browser else { return }
    removeService(named: service.name)
    sink?(["type": "lost", "name": service.name])
  }

  func netService(_ sender: NetService, didNotResolve error: [String: NSNumber]) {
    if services[sender.name] === sender { removeService(named: sender.name) }
  }

  func netServiceDidResolveAddress(_ sender: NetService) {
    guard services[sender.name] === sender, (1...65535).contains(sender.port),
      let host = sender.addresses?.lazy.compactMap(Self.ipv4).first
    else { return }
    sink?(["type": "found", "name": sender.name, "host": host, "port": sender.port])
  }

  private func removeService(named name: String) {
    guard let service = services.removeValue(forKey: name) else { return }
    service.delegate = nil
    service.stop()
  }

  private static func ipv4(_ data: Data) -> String? {
    var address = sockaddr_in()
    guard data.count >= MemoryLayout<sockaddr_in>.size else { return nil }
    _ = withUnsafeMutableBytes(of: &address) { data.copyBytes(to: $0) }
    guard Int32(address.sin_family) == AF_INET else { return nil }
    var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
    let capacity = socklen_t(buffer.count)
    guard inet_ntop(AF_INET, &address.sin_addr, &buffer, capacity) != nil else { return nil }
    return String(cString: buffer)
  }
}
