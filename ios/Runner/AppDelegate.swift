import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate {
  private var videoEngine: IosVideoRecordingEngine?
  private let streamHandler = VideoEventStreamHandler()

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GeneratedPluginRegistrant.register(with: self)

    if let registrar = self.registrar(forPlugin: "AnonimCamVideoRecorder") {
      let engine = IosVideoRecordingEngine(
        textureRegistry: registrar.textures(),
        onEvent: { [weak self] event in
          self?.streamHandler.send(event)
        }
      )
      self.videoEngine = engine

      let eventChannel = FlutterEventChannel(
        name: "com.anonimcam.anonimcam/video_recorder_events",
        binaryMessenger: registrar.messenger()
      )
      eventChannel.setStreamHandler(streamHandler)

      let methodChannel = FlutterMethodChannel(
        name: "com.anonimcam.anonimcam/video_recorder",
        binaryMessenger: registrar.messenger()
      )
      methodChannel.setMethodCallHandler { [weak self] call, result in
        self?.handleMethodCall(call, engine: engine, result: result)
      }

      let systemIoChannel = FlutterMethodChannel(
        name: "com.anonimcam.anonimcam/system_io",
        binaryMessenger: registrar.messenger()
      )
      systemIoChannel.setMethodCallHandler { [weak self] call, result in
        self?.handleSystemIoCall(call, result: result)
      }
    }

    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  private func handleSystemIoCall(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any]
    switch call.method {
    case "getAvailableBytes":
      let path = (args?["path"] as? String) ?? NSHomeDirectory()
      let url = URL(fileURLWithPath: path)
      do {
        let vals = try url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        if let bytes = vals.volumeAvailableCapacityForImportantUsage {
          result(bytes)
        } else {
          let attrs = try FileManager.default.attributesOfFileSystem(forPath: NSHomeDirectory())
          let free = (attrs[.systemFreeSize] as? NSNumber)?.int64Value ?? 0
          result(free)
        }
      } catch {
        result(FlutterError(code: "STAT_ERROR", message: error.localizedDescription, details: nil))
      }

    case "exportFile":
      guard
        let sourcePath = args?["sourcePath"] as? String,
        let fileName = args?["fileName"] as? String,
        FileManager.default.fileExists(atPath: sourcePath)
      else {
        result(FlutterError(code: "INVALID_ARGS", message: "Kaynak dosya bulunamadi", details: nil))
        return
      }
      do {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        let exportDir = docs.appendingPathComponent("Exports", isDirectory: true)
        try FileManager.default.createDirectory(at: exportDir, withIntermediateDirectories: true)
        let dst = exportDir.appendingPathComponent(fileName)
        if FileManager.default.fileExists(atPath: dst.path) {
          try FileManager.default.removeItem(at: dst)
        }
        try FileManager.default.copyItem(at: URL(fileURLWithPath: sourcePath), to: dst)
        result("Dosyalar/AnonimCam/Exports/\(fileName)")
      } catch {
        result(FlutterError(code: "EXPORT_ERROR", message: error.localizedDescription, details: nil))
      }

    default:
      result(FlutterMethodNotImplemented)
    }
  }

  override func applicationWillTerminate(_ application: UIApplication) {
    videoEngine?.releaseAll()
    videoEngine = nil
    super.applicationWillTerminate(application)
  }

  private func handleMethodCall(
    _ call: FlutterMethodCall,
    engine: IosVideoRecordingEngine,
    result: @escaping FlutterResult
  ) {
    let args = call.arguments as? [String: Any]

    switch call.method {
    case "startRecording":
      guard let outputPath = args?["outputPath"] as? String, !outputPath.isEmpty else {
        result(FlutterError(code: "INVALID_ARGS", message: "outputPath gerekli", details: nil))
        return
      }
      let width = (args?["width"] as? NSNumber)?.intValue ?? 1080
      let height = (args?["height"] as? NSNumber)?.intValue ?? 1920
      let fps = (args?["fps"] as? NSNumber)?.intValue ?? 30
      let isFront = (args?["isFrontCamera"] as? Bool) ?? false
      let effect = (args?["effect"] as? NSNumber)?.intValue ?? 0
      let intensity = (args?["intensity"] as? NSNumber)?.floatValue ?? 0.7
      let disabledIds = (args?["disabledIds"] as? [NSNumber])?.map { $0.intValue } ?? []
      let highAccuracy = (args?["highAccuracy"] as? Bool) ?? false
      let enableAudio = (args?["enableAudio"] as? Bool) ?? true
      let audioAnonymization = (args?["audioAnonymization"] as? Bool) ?? false

      engine.startRecording(
        outputPath: outputPath,
        requestedWidth: width,
        requestedHeight: height,
        requestedFps: fps,
        isFrontCamera: isFront,
        effect: effect,
        intensity: intensity,
        disabledIds: disabledIds,
        highAccuracy: highAccuracy,
        enableAudio: enableAudio,
        audioAnonymization: audioAnonymization
      ) { res in
        switch res {
        case .success(let map):
          result(map)
        case .failure(let err):
          result(FlutterError(code: "RECORD_START_ERROR", message: err.localizedDescription, details: nil))
        }
      }

    case "stopRecording":
      engine.stopRecording { res in
        switch res {
        case .success(let map):
          result(map)
        case .failure(let err):
          result(FlutterError(code: "RECORD_STOP_ERROR", message: err.localizedDescription, details: nil))
        }
      }

    case "updateFaces":
      if let raw = args?["faces"] as? [[NSNumber]] {
        let rects = raw.map { row in row.map { $0.doubleValue } }
        engine.updateFaces(rects)
      } else {
        engine.updateFaces(nil)
      }
      result(nil)

    case "setEffect":
      let effect = (args?["effect"] as? NSNumber)?.intValue ?? 0
      engine.setEffect(effect)
      result(nil)

    case "setIntensity":
      let intensity = (args?["intensity"] as? NSNumber)?.floatValue ?? 0.7
      engine.setIntensity(intensity)
      result(nil)

    case "setDisabledFaces":
      let ids = (args?["disabledIds"] as? [NSNumber])?.map { $0.intValue } ?? []
      engine.setDisabledFaces(ids)
      result(nil)

    case "setAudioAnonymization":
      let enabled = (args?["enabled"] as? Bool) ?? false
      engine.setAudioAnonymization(enabled)
      result(nil)

    default:
      result(FlutterMethodNotImplemented)
    }
  }
}

private final class VideoEventStreamHandler: NSObject, FlutterStreamHandler {
  private var eventSink: FlutterEventSink?

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    self.eventSink = events
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    self.eventSink = nil
    return nil
  }

  func send(_ event: [String: Any]) {
    eventSink?(event)
  }
}
