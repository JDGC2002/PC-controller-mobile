import AVFoundation
import Darwin
import Flutter
import Network
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let discovery = PcDiscovery()
  private let monitorAudio = PcMonitorAudio()

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let messenger = engineBridge.applicationRegistrar.messenger()
    FlutterMethodChannel(name: "pc_controller/monitor_audio", binaryMessenger: messenger)
      .setMethodCallHandler { [weak self] call, result in
        guard let audio = self?.monitorAudio else { result(FlutterMethodNotImplemented); return }
        do {
          switch call.method {
          case "start":
            if let rate = call.arguments as? Int { try audio.start(rate: rate) }
          case "write":
            if let bytes = call.arguments as? FlutterStandardTypedData { audio.write(bytes.data) }
          case "stop":
            audio.stop()
          default:
            result(FlutterMethodNotImplemented)
            return
          }
          result(nil)
        } catch {
          audio.stop()
          result(FlutterError(code: "monitor_audio", message: error.localizedDescription, details: nil))
        }
      }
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

private final class PcMonitorAudio {
  private let engine = AVAudioEngine()
  private let player = AVAudioPlayerNode()
  private var format: AVAudioFormat?
  private var queued = 0
  private var generation = 0

  init() { engine.attach(player) }

  func start(rate: Int) throws {
    stop()
    guard (8000...192000).contains(rate),
      let format = AVAudioFormat(standardFormatWithSampleRate: Double(rate), channels: 2)
    else { throw NSError(domain: "PCController.MonitorAudio", code: 1) }
    try AVAudioSession.sharedInstance().setCategory(.playback, options: [.mixWithOthers])
    try AVAudioSession.sharedInstance().setActive(true)
    engine.connect(player, to: engine.mainMixerNode, format: format)
    self.format = format
    try engine.start()
    player.play()
  }

  func write(_ data: Data) {
    guard queued < 5, data.count >= 4, data.count <= 256000, data.count % 4 == 0,
      let format, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: UInt32(data.count / 4)),
      let channels = buffer.floatChannelData else { return }
    buffer.frameLength = buffer.frameCapacity
    data.withUnsafeBytes { raw in
      for index in 0..<Int(buffer.frameLength) {
        let offset = index * 4
        for channel in 0..<2 {
          let sample = raw.loadUnaligned(fromByteOffset: offset + channel * 2, as: Int16.self)
          channels[channel][index] = Float(Int16(littleEndian: sample)) / 32768
        }
      }
    }
    queued += 1
    let current = generation
    player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
      DispatchQueue.main.async {
        if let self, self.generation == current { self.queued -= 1 }
      }
    }
  }

  func stop() {
    generation += 1
    queued = 0
    guard format != nil else { return }
    player.stop()
    engine.stop()
    engine.disconnectNodeOutput(player)
    format = nil
    try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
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
