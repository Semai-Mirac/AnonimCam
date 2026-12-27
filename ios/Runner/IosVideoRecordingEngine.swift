import AVFoundation
import CoreMedia
import CoreVideo
import Flutter
import Foundation
import Vision

/// iOS native kalici video kayit motoru:
/// AVCaptureSession -> Vision yuz tespiti + CoreImage/Metal efekt isleme
/// -> AVAssetWriter + AVAssetWriterInputPixelBufferAdaptor (dikey MP4)
/// + PitchShiftAudioCapture (AVAudioEngine / AVAudioUnitTimePitch -> AAC).
final class IosVideoRecordingEngine: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
  private let textureRegistry: FlutterTextureRegistry
  private let onEvent: ([String: Any]) -> Void

  private let sessionQueue = DispatchQueue(label: "com.anonimcam.ios.session")
  private let videoQueue = DispatchQueue(label: "com.anonimcam.ios.video", qos: .userInteractive)
  private let writerQueue = DispatchQueue(label: "com.anonimcam.ios.writer", qos: .userInitiated)
  private let visionQueue = DispatchQueue(label: "com.anonimcam.ios.vision", qos: .userInitiated)

  private let paramsLock = NSLock()
  private var effectIndex: Int = 0
  private var intensity: Float = 0.7
  private var disabledIds: Set<Int> = []
  private var externalFaces: [SIMD4<Float>]?
  private var nativeFaces: [SIMD4<Float>] = []
  private var audioAnonymization: Bool = false

  private var isRecording = false
  private var isDetectingFace = false
  private var lastVisionTimeMs: Int64 = 0
  private var minVisionIntervalMs: Int64 = 75

  private var captureSession: AVCaptureSession?
  private var previewTexture: FlutterPreviewTexture?
  private let renderer = FaceEffectRenderer()
  private let tracker = IosNativeFaceTracker()

  private var assetWriter: AVAssetWriter?
  private var videoInput: AVAssetWriterInput?
  private var pixelAdaptor: AVAssetWriterInputPixelBufferAdaptor?
  private var audioInput: AVAssetWriterInput?
  private var audioCapture: PitchShiftAudioCapture?

  private var writerSessionStarted = false
  private var firstVideoPts: CMTime = .invalid
  private var lastVideoPts: CMTime = .invalid
  private var lastAudioPts: CMTime = .invalid
  private var writtenVideoFrames = 0

  private var outputPath: String = ""
  private var tempOutputURL: URL?
  private var targetWidth: Int = 1080
  private var targetHeight: Int = 1920
  private var targetFps: Int = 30
  private var isFrontCamera: Bool = false
  private var hardwareOrientedPortrait: Bool = false
  private var recordingStartUptime: TimeInterval = 0

  init(textureRegistry: FlutterTextureRegistry, onEvent: @escaping ([String: Any]) -> Void) {
    self.textureRegistry = textureRegistry
    self.onEvent = onEvent
    super.init()
  }

  func setEffect(_ effect: Int) {
    paramsLock.lock()
    effectIndex = min(max(effect, 0), 3)
    paramsLock.unlock()
  }

  func setIntensity(_ value: Float) {
    paramsLock.lock()
    intensity = min(max(value, 0.0), 1.0)
    paramsLock.unlock()
  }

  func setDisabledFaces(_ ids: [Int]) {
    paramsLock.lock()
    disabledIds = Set(ids)
    paramsLock.unlock()
  }

  func setAudioAnonymization(_ enabled: Bool) {
    paramsLock.lock()
    audioAnonymization = enabled
    let audio = audioCapture
    paramsLock.unlock()
    audio?.setPitchShiftEnabled(enabled)
  }

  func updateFaces(_ rects: [[Double]]?) {
    paramsLock.lock()
    if let rects = rects {
      externalFaces = rects.compactMap { r in
        guard r.count >= 4 else { return nil }
        return SIMD4<Float>(Float(r[0]), Float(r[1]), Float(r[2]), Float(r[3]))
      }
    } else {
      externalFaces = nil
    }
    paramsLock.unlock()
  }

  func startRecording(
    outputPath: String,
    requestedWidth: Int,
    requestedHeight: Int,
    requestedFps: Int,
    isFrontCamera: Bool,
    effect: Int,
    intensity: Float,
    disabledIds: [Int],
    highAccuracy: Bool,
    enableAudio: Bool,
    audioAnonymization: Bool,
    completion: @escaping (Result<[String: Any], Error>) -> Void
  ) {
    // Mikrofon izni gerekiyorsa once izin kontrolu / istegi yap
    if enableAudio && AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
      AVCaptureDevice.requestAccess(for: .audio) { [weak self] _ in
        self?.startRecordingAuthorized(
          outputPath: outputPath,
          requestedWidth: requestedWidth,
          requestedHeight: requestedHeight,
          requestedFps: requestedFps,
          isFrontCamera: isFrontCamera,
          effect: effect,
          intensity: intensity,
          disabledIds: disabledIds,
          highAccuracy: highAccuracy,
          enableAudio: enableAudio,
          audioAnonymization: audioAnonymization,
          completion: completion
        )
      }
      return
    }

    startRecordingAuthorized(
      outputPath: outputPath,
      requestedWidth: requestedWidth,
      requestedHeight: requestedHeight,
      requestedFps: requestedFps,
      isFrontCamera: isFrontCamera,
      effect: effect,
      intensity: intensity,
      disabledIds: disabledIds,
      highAccuracy: highAccuracy,
      enableAudio: enableAudio,
      audioAnonymization: audioAnonymization,
      completion: completion
    )
  }

  private func startRecordingAuthorized(
    outputPath: String,
    requestedWidth: Int,
    requestedHeight: Int,
    requestedFps: Int,
    isFrontCamera: Bool,
    effect: Int,
    intensity: Float,
    disabledIds: [Int],
    highAccuracy: Bool,
    enableAudio: Bool,
    audioAnonymization: Bool,
    completion: @escaping (Result<[String: Any], Error>) -> Void
  ) {
    sessionQueue.async { [weak self] in
      guard let self = self else { return }
      if self.isRecording {
        DispatchQueue.main.async {
          completion(.failure(Self.makeError("Kayit zaten devam ediyor")))
        }
        return
      }

      let position: AVCaptureDevice.Position = isFrontCamera ? .front : .back
      guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position)
        ?? AVCaptureDevice.default(for: .video)
      else {
        DispatchQueue.main.async {
          completion(.failure(Self.makeError("Kamera cihazi bulunamadi")))
        }
        return
      }

      let resolved = Self.resolveProfile(
        device: device,
        requestedWidth: min(requestedWidth, requestedHeight),
        requestedHeight: max(requestedWidth, requestedHeight),
        requestedFps: requestedFps
      )

      self.paramsLock.lock()
      self.effectIndex = min(max(effect, 0), 3)
      self.intensity = min(max(intensity, 0.0), 1.0)
      self.disabledIds = Set(disabledIds)
      self.externalFaces = nil
      self.nativeFaces = []
      self.audioAnonymization = audioAnonymization
      self.paramsLock.unlock()

      self.outputPath = outputPath
      self.targetWidth = resolved.width
      self.targetHeight = resolved.height
      self.targetFps = resolved.fps
      self.isFrontCamera = isFrontCamera
      self.minVisionIntervalMs = highAccuracy ? 95 : 66
      self.lastVisionTimeMs = 0
      self.isDetectingFace = false
      self.tracker.reset()

      // Gecici dosya uzerine yazip finishWriting sonrasinda atomik olarak tasiyoruz (moov garantisi).
      let tempURL = URL(fileURLWithPath: outputPath + ".part.mp4")
      try? FileManager.default.removeItem(at: tempURL)
      self.tempOutputURL = tempURL

      do {
        // 1. AVCaptureSession kurulumu
        let session = AVCaptureSession()
        session.beginConfiguration()
        session.automaticallyConfiguresApplicationAudioSession = false

        let videoDeviceInput = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(videoDeviceInput) else {
          session.commitConfiguration()
          throw Self.makeError("Kamera girisi eklenemedi")
        }
        session.addInput(videoDeviceInput)

        try device.lockForConfiguration()
        if let bestFormat = resolved.format {
          device.activeFormat = bestFormat
        }
        let frameDuration = CMTime(value: 1, timescale: CMTimeScale(resolved.fps))
        device.activeVideoMinFrameDuration = frameDuration
        device.activeVideoMaxFrameDuration = frameDuration
        device.unlockForConfiguration()

        let dataOutput = AVCaptureVideoDataOutput()
        dataOutput.videoSettings = [
          kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ]
        dataOutput.alwaysDiscardsLateVideoFrames = true
        dataOutput.setSampleBufferDelegate(self, queue: self.videoQueue)
        guard session.canAddOutput(dataOutput) else {
          session.commitConfiguration()
          throw Self.makeError("Video cikisi eklenemedi")
        }
        session.addOutput(dataOutput)

        var portraitSupported = false
        if let conn = dataOutput.connection(with: .video) {
          if conn.isVideoOrientationSupported {
            conn.videoOrientation = .portrait
            portraitSupported = true
          }
          if conn.isVideoMirroringSupported {
            conn.automaticallyAdjustsVideoMirroring = false
            conn.isVideoMirrored = isFrontCamera
          }
        }
        self.hardwareOrientedPortrait = portraitSupported
        session.commitConfiguration()

        // 2. Ses yakalama & pitch-shifting (izin varsa)
        let audioAllowed = enableAudio && AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        var activeAudio: PitchShiftAudioCapture?
        var audioStarted = false
        if audioAllowed {
          let cap = PitchShiftAudioCapture(initialPitchShift: audioAnonymization)
          audioStarted = cap.start()
          if audioStarted {
            activeAudio = cap
          }
        }

        // 3. AVAssetWriter (dikey portrait boyutlar -> transform = .identity, metadata tamamen bos)
        let writer = try AVAssetWriter(outputURL: tempURL, fileType: .mp4)
        writer.metadata = []
        writer.shouldOptimizeForNetworkUse = true
        let bitrate = Self.targetBitrate(width: resolved.width, fps: resolved.fps)
        let videoSettings: [String: Any] = [
          AVVideoCodecKey: AVVideoCodecType.h264,
          AVVideoWidthKey: resolved.width,
          AVVideoHeightKey: resolved.height,
          AVVideoCompressionPropertiesKey: [
            AVVideoAverageBitRateKey: bitrate,
            AVVideoExpectedSourceFrameRateKey: resolved.fps,
            AVVideoMaxKeyFrameIntervalKey: resolved.fps,
            AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
          ],
        ]
        let vInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        vInput.expectsMediaDataInRealTime = true
        vInput.transform = .identity
        vInput.metadata = []

        let adaptorAttrs: [String: Any] = [
          kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
          kCVPixelBufferWidthKey as String: resolved.width,
          kCVPixelBufferHeightKey as String: resolved.height,
          kCVPixelBufferMetalCompatibilityKey as String: true,
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
          assetWriterInput: vInput,
          sourcePixelBufferAttributes: adaptorAttrs
        )
        guard writer.canAdd(vInput) else {
          activeAudio?.stop()
          throw Self.makeError("AVAssetWriter video girisi eklenemedi")
        }
        writer.add(vInput)

        var aInput: AVAssetWriterInput?
        if let cap = activeAudio, audioStarted {
          let audioSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: cap.sampleRate,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 128_000,
          ]
          let ai = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
          ai.expectsMediaDataInRealTime = true
          ai.metadata = []
          if writer.canAdd(ai) {
            writer.add(ai)
            aInput = ai
          }
        }

        guard writer.startWriting() else {
          activeAudio?.stop()
          throw writer.error ?? Self.makeError("AVAssetWriter baslatilamadi")
        }

        // 4. Flutter canli onizleme texture'i
        var tex: FlutterPreviewTexture?
        DispatchQueue.main.sync {
          tex = FlutterPreviewTexture(registry: self.textureRegistry)
        }

        self.writerQueue.sync {
          self.assetWriter = writer
          self.videoInput = vInput
          self.pixelAdaptor = adaptor
          self.audioInput = aInput
          self.writerSessionStarted = false
          self.firstVideoPts = .invalid
          self.lastVideoPts = .invalid
          self.lastAudioPts = .invalid
          self.writtenVideoFrames = 0
        }

        if let cap = activeAudio {
          cap.onSampleBuffer = { [weak self] sb in
            self?.appendAudioSampleBuffer(sb)
          }
        }

        self.paramsLock.lock()
        self.audioCapture = activeAudio
        self.paramsLock.unlock()

        self.previewTexture = tex
        self.captureSession = session
        self.recordingStartUptime = ProcessInfo.processInfo.systemUptime
        self.isRecording = true

        session.startRunning()

        let textureId = tex?.textureId ?? -1
        let hasAudio = (aInput != nil)
        DispatchQueue.main.async {
          completion(.success([
            "textureId": textureId,
            "width": resolved.width,
            "height": resolved.height,
            "fps": resolved.fps,
            "audioEnabled": hasAudio,
          ]))
        }
      } catch {
        self.cleanupAll()
        DispatchQueue.main.async {
          completion(.failure(error))
        }
      }
    }
  }

  func stopRecording(completion: @escaping (Result<[String: Any], Error>) -> Void) {
    sessionQueue.async { [weak self] in
      guard let self = self else { return }
      guard self.isRecording else {
        DispatchQueue.main.async {
          completion(.failure(Self.makeError("Aktif kayit yok")))
        }
        return
      }

      self.isRecording = false
      let durationMs = max(
        0,
        Int64((ProcessInfo.processInfo.systemUptime - self.recordingStartUptime) * 1000.0)
      )

      self.captureSession?.stopRunning()
      self.captureSession = nil

      self.paramsLock.lock()
      let audio = self.audioCapture
      self.audioCapture = nil
      self.paramsLock.unlock()
      audio?.onSampleBuffer = nil
      audio?.stop()

      let finalPath = self.outputPath
      let tempURL = self.tempOutputURL
      let width = self.targetWidth
      let height = self.targetHeight
      let fps = self.targetFps

      self.writerQueue.async {
        guard let writer = self.assetWriter, self.writerSessionStarted, self.writtenVideoFrames > 0 else {
          self.assetWriter?.cancelWriting()
          self.resetWriterFields()
          if let t = tempURL { try? FileManager.default.removeItem(at: t) }
          self.releasePreviewTextureOnMain()
          DispatchQueue.main.async {
            completion(.failure(Self.makeError("Video karesi yazilamadi")))
          }
          return
        }

        self.videoInput?.markAsFinished()
        self.audioInput?.markAsFinished()

        writer.finishWriting {
          let writerStatus = writer.status
          let writerError = writer.error
          self.resetWriterFields()
          self.releasePreviewTextureOnMain()

          let finalURL = URL(fileURLWithPath: finalPath)
          if writerStatus == .completed, let t = tempURL {
            do {
              if FileManager.default.fileExists(atPath: finalPath) {
                try FileManager.default.removeItem(at: finalURL)
              }
              try FileManager.default.moveItem(at: t, to: finalURL)
              DispatchQueue.main.async {
                completion(.success([
                  "path": finalPath,
                  "width": width,
                  "height": height,
                  "fps": fps,
                  "durationMs": durationMs,
                ]))
              }
            } catch {
              try? FileManager.default.removeItem(at: t)
              DispatchQueue.main.async {
                completion(.failure(error))
              }
            }
          } else {
            if let t = tempURL { try? FileManager.default.removeItem(at: t) }
            DispatchQueue.main.async {
              completion(.failure(writerError ?? Self.makeError("MP4 dosyasi kapatilamadi")))
            }
          }
        }
      }
    }
  }

  func releaseAll() {
    if isRecording {
      stopRecording { _ in }
    } else {
      cleanupAll()
    }
  }

  // MARK: - AVCaptureVideoDataOutputSampleBufferDelegate

  func captureOutput(
    _ output: AVCaptureOutput,
    didOutput sampleBuffer: CMSampleBuffer,
    from connection: AVCaptureConnection
  ) {
    guard isRecording, let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
      return
    }
    let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
    guard pts.isValid else { return }

    // 1. Arka planda Vision yuz tespiti (kare atlamali, video kaydini bekletmez)
    maybeDetectFaces(in: pixelBuffer)

    // 2. Guncel thread-safe yuz listesi ve efekt parametreleri
    paramsLock.lock()
    let faces = externalFaces ?? nativeFaces
    let effect = effectIndex
    let curIntensity = intensity
    paramsLock.unlock()

    let targetSize = CGSize(width: targetWidth, height: targetHeight)
    let fallbackMirror = isFrontCamera && !hardwareOrientedPortrait

    // 3. CoreImage / Metal ile yeni CVPixelBuffer uzerine efektleri kalici isle
    writerQueue.async { [weak self] in
      guard let self = self, self.isRecording,
            let writer = self.assetWriter,
            writer.status == .writing,
            let vInput = self.videoInput,
            let adaptor = self.pixelAdaptor
      else { return }

      if !self.writerSessionStarted {
        writer.startSession(atSourceTime: pts)
        self.writerSessionStarted = true
        self.firstVideoPts = pts
      }

      if self.lastVideoPts.isValid && CMTimeCompare(pts, self.lastVideoPts) <= 0 {
        return
      }
      guard vInput.isReadyForMoreMediaData, let pool = adaptor.pixelBufferPool else {
        return
      }

      var outBufferOpt: CVPixelBuffer?
      let status = CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &outBufferOpt)
      guard status == kCVReturnSuccess, let outBuffer = outBufferOpt else {
        return
      }

      self.renderer.render(
        inputBuffer: pixelBuffer,
        to: outBuffer,
        targetSize: targetSize,
        faces: faces,
        effect: effect,
        intensity: curIntensity,
        isFrontCameraFallbackMirror: fallbackMirror
      )

      if adaptor.append(outBuffer, withPresentationTime: pts) {
        self.lastVideoPts = pts
        self.writtenVideoFrames += 1
      }

      // Ayni anonimlestirilmis kareyi Flutter canli onizleme yuzeyine ver
      self.previewTexture?.update(pixelBuffer: outBuffer)
    }
  }

  private func appendAudioSampleBuffer(_ sampleBuffer: CMSampleBuffer) {
    guard isRecording else { return }
    let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
    guard pts.isValid else { return }

    writerQueue.async { [weak self] in
      guard let self = self, self.isRecording,
            self.writerSessionStarted,
            let writer = self.assetWriter,
            writer.status == .writing,
            let aInput = self.audioInput,
            aInput.isReadyForMoreMediaData
      else { return }

      if self.firstVideoPts.isValid && CMTimeCompare(pts, self.firstVideoPts) < 0 {
        return
      }
      if self.lastAudioPts.isValid && CMTimeCompare(pts, self.lastAudioPts) <= 0 {
        return
      }
      if aInput.append(sampleBuffer) {
        self.lastAudioPts = pts
      }
    }
  }

  // MARK: - On-Device Vision Yuz Tespiti

  private func maybeDetectFaces(in pixelBuffer: CVPixelBuffer) {
    let nowMs = Int64(ProcessInfo.processInfo.systemUptime * 1000.0)
    paramsLock.lock()
    if isDetectingFace || (nowMs - lastVisionTimeMs) < minVisionIntervalMs {
      paramsLock.unlock()
      return
    }
    isDetectingFace = true
    lastVisionTimeMs = nowMs
    paramsLock.unlock()

    let isLandscape = CVPixelBufferGetWidth(pixelBuffer) > CVPixelBufferGetHeight(pixelBuffer)
    let orientation: CGImagePropertyOrientation
    if isLandscape {
      orientation = isFrontCamera ? .leftMirrored : .right
    } else {
      orientation = .up
    }

    visionQueue.async { [weak self] in
      guard let self = self else { return }
      defer {
        self.paramsLock.lock()
        self.isDetectingFace = false
        self.paramsLock.unlock()
      }

      let request = VNDetectFaceRectanglesRequest()
      let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: orientation, options: [:])
      do {
        try handler.perform([request])
        let observations = request.results ?? []
        let rawFaces: [CGRect] = observations.map { obs in
          let b = obs.boundingBox
          // Vision alt-sol -> Flutter/Core ust-sol normalize koordinatlar
          let left = b.minX
          let top = 1.0 - b.maxY
          let width = b.width
          let height = b.height
          return CGRect(x: left, y: top, width: width, height: height)
        }

        let tracked = self.tracker.update(
          detections: rawFaces,
          nowMs: Int64(ProcessInfo.processInfo.systemUptime * 1000.0)
        )

        self.paramsLock.lock()
        let disabled = self.disabledIds
        let anonymized: [SIMD4<Float>] = tracked.compactMap { tf in
          if disabled.contains(tf.id) { return nil }
          return SIMD4<Float>(
            Float(tf.rect.minX),
            Float(tf.rect.minY),
            Float(tf.rect.maxX),
            Float(tf.rect.maxY)
          )
        }
        self.nativeFaces = anonymized
        self.paramsLock.unlock()

        // UI katmaninda yalnizca yesil takip cerceveleri icin gonderilir (MP4'e basilmaz).
        let eventPayload: [[String: Any]] = tracked.map { tf in
          [
            "id": tf.id,
            "left": Double(tf.rect.minX),
            "top": Double(tf.rect.minY),
            "right": Double(tf.rect.maxX),
            "bottom": Double(tf.rect.maxY),
            "isStale": tf.isStale,
          ]
        }
        DispatchQueue.main.async { [weak self] in
          guard let self = self, self.isRecording else { return }
          self.onEvent(["type": "faces", "faces": eventPayload])
        }
      } catch {
        // Tek kare tespit hatasi video kaydini durdurmaz.
      }
    }
  }

  // MARK: - Yardimcilar ve Profil Fallback

  private func resetWriterFields() {
    assetWriter = nil
    videoInput = nil
    pixelAdaptor = nil
    audioInput = nil
    writerSessionStarted = false
    writtenVideoFrames = 0
  }

  private func releasePreviewTextureOnMain() {
    let tex = previewTexture
    previewTexture = nil
    DispatchQueue.main.async {
      tex?.releaseTexture()
    }
  }

  private func cleanupAll() {
    isRecording = false
    captureSession?.stopRunning()
    captureSession = nil

    paramsLock.lock()
    let audio = audioCapture
    audioCapture = nil
    paramsLock.unlock()
    audio?.stop()

    writerQueue.sync {
      assetWriter?.cancelWriting()
      resetWriterFields()
    }
    if let t = tempOutputURL {
      try? FileManager.default.removeItem(at: t)
      tempOutputURL = nil
    }
    releasePreviewTextureOnMain()
  }

  private struct ResolvedIosProfile {
    let width: Int
    let height: Int
    let fps: Int
    let format: AVCaptureDevice.Format?
  }

  private static func resolveProfile(
    device: AVCaptureDevice,
    requestedWidth: Int,
    requestedHeight: Int,
    requestedFps: Int
  ) -> ResolvedIosProfile {
    let candidates: [(w: Int, h: Int, fps: Int)] = [
      (requestedWidth, requestedHeight, requestedFps),
      (1080, 1920, 60),
      (1080, 1920, 30),
      (720, 1280, 30),
    ]

    for c in candidates {
      // Kamera sensor formatlari yatay (orn. 1920x1080) olarak raporlanir
      let sensorW = Int32(max(c.w, c.h))
      let sensorH = Int32(min(c.w, c.h))
      for fmt in device.formats {
        let dims = CMVideoFormatDescriptionGetDimensions(fmt.formatDescription)
        guard dims.width == sensorW && dims.height == sensorH else { continue }
        let supportsFps = fmt.videoSupportedFrameRateRanges.contains { range in
          Double(c.fps) >= range.minFrameRate && Double(c.fps) <= range.maxFrameRate + 0.5
        }
        if supportsFps {
          return ResolvedIosProfile(width: c.w, height: c.h, fps: c.fps, format: fmt)
        }
      }
    }
    return ResolvedIosProfile(width: 720, height: 1280, fps: 30, format: nil)
  }

  private static func targetBitrate(width: Int, fps: Int) -> Int {
    if width >= 1080 && fps >= 60 { return 16_000_000 }
    if width >= 1080 { return 10_000_000 }
    return 6_000_000
  }

  private static func makeError(_ message: String) -> NSError {
    NSError(domain: "com.anonimcam.video", code: -1, userInfo: [NSLocalizedDescriptionKey: message])
  }
}

// MARK: - IoU + EMA Yuz Takipci (%13 genisletme + 200 ms kayip tamponu)

private struct TrackedIosFace {
  let id: Int
  let rect: CGRect
  let isStale: Bool
}

private final class IosNativeFaceTracker {
  private struct Track {
    var rect: CGRect
    var rawCenter: CGPoint
    var vx: CGFloat
    var vy: CGFloat
    var lastSeenMs: Int64
    var lastUpdateMs: Int64
    var seenThisFrame: Bool
  }

  private let expandFactor: CGFloat = 0.14
  private let graceMs: Int64 = 250
  private let minAlpha: CGFloat = 0.45
  private let maxAlpha: CGFloat = 0.90
  private let predictionLeadMs: CGFloat = 28.0

  private var tracks: [Int: Track] = [:]
  private var nextId: Int = 1

  func reset() {
    tracks.removeAll()
    nextId = 1
  }

  func update(detections: [CGRect], nowMs: Int64) -> [TrackedIosFace] {
    for key in tracks.keys {
      tracks[key]?.seenThisFrame = false
    }

    for raw in detections {
      let expanded = expand(raw)
      if let matchedId = bestMatch(for: expanded) {
        apply(id: matchedId, expanded: expanded, nowMs: nowMs)
      } else {
        let id = nextId
        nextId += 1
        tracks[id] = Track(
          rect: expanded,
          rawCenter: CGPoint(x: expanded.midX, y: expanded.midY),
          vx: 0,
          vy: 0,
          lastSeenMs: nowMs,
          lastUpdateMs: nowMs,
          seenThisFrame: true
        )
      }
    }

    tracks = tracks.filter { nowMs - $0.value.lastSeenMs <= graceMs }
    for key in tracks.keys {
      guard var t = tracks[key], !t.seenThisFrame else { continue }
      let dt = CGFloat(min(max(nowMs - t.lastUpdateMs, 0), graceMs))
      if dt > 0 && (t.vx != 0 || t.vy != 0) {
        t.rect = shiftClamped(t.rect, dx: t.vx * dt, dy: t.vy * dt)
        t.vx *= 0.85
        t.vy *= 0.85
      }
      t.lastUpdateMs = nowMs
      tracks[key] = t
    }
    return tracks
      .sorted { $0.key < $1.key }
      .map { TrackedIosFace(id: $0.key, rect: $0.value.rect, isStale: !$0.value.seenThisFrame) }
  }

  private func apply(id: Int, expanded: CGRect, nowMs: Int64) {
    guard var t = tracks[id] else { return }
    let dt = nowMs - t.lastSeenMs
    if dt > 0 && dt <= 500 {
      let maxV: CGFloat = 0.004
      let instVx = min(max((expanded.midX - t.rawCenter.x) / CGFloat(dt), -maxV), maxV)
      let instVy = min(max((expanded.midY - t.rawCenter.y) / CGFloat(dt), -maxV), maxV)
      t.vx = (t.vx == 0) ? instVx : (t.vx * 0.4 + instVx * 0.6)
      t.vy = (t.vy == 0) ? instVy : (t.vy * 0.4 + instVy * 0.6)
    } else if dt > 500 {
      t.vx = 0
      t.vy = 0
    }

    let projected = (predictionLeadMs > 0 && (t.vx != 0 || t.vy != 0))
      ? shiftClamped(expanded, dx: t.vx * predictionLeadMs, dy: t.vy * predictionLeadMs)
      : expanded

    let dx = projected.midX - t.rect.midX
    let dy = projected.midY - t.rect.midY
    let shift = hypot(dx, dy)
    let alpha = min(max(minAlpha + shift * 4.0, minAlpha), maxAlpha)
    let minX = t.rect.minX + (projected.minX - t.rect.minX) * alpha
    let minY = t.rect.minY + (projected.minY - t.rect.minY) * alpha
    let maxX = t.rect.maxX + (projected.maxX - t.rect.maxX) * alpha
    let maxY = t.rect.maxY + (projected.maxY - t.rect.maxY) * alpha
    t.rect = CGRect(x: minX, y: minY, width: max(0.01, maxX - minX), height: max(0.01, maxY - minY))
    t.rawCenter = CGPoint(x: expanded.midX, y: expanded.midY)
    t.lastSeenMs = nowMs
    t.lastUpdateMs = nowMs
    t.seenThisFrame = true
    tracks[id] = t
  }

  private func shiftClamped(_ r: CGRect, dx: CGFloat, dy: CGFloat) -> CGRect {
    let w = r.width
    let h = r.height
    let left = min(max(r.minX + dx, 0.0), max(0.0, 1.0 - w))
    let top = min(max(r.minY + dy, 0.0), max(0.0, 1.0 - h))
    return CGRect(x: left, y: top, width: w, height: h)
  }

  private func bestMatch(for rect: CGRect) -> Int? {
    var bestId: Int?
    var bestScore: CGFloat = 0.30
    for (id, t) in tracks where !t.seenThisFrame {
      let score = iou(t.rect, rect)
      if score > bestScore {
        bestScore = score
        bestId = id
      }
    }
    return bestId
  }

  private func expand(_ r: CGRect) -> CGRect {
    let dx = r.width * expandFactor
    let dy = r.height * expandFactor
    let left = min(max(r.minX - dx, 0.0), 1.0)
    let top = min(max(r.minY - dy, 0.0), 1.0)
    let right = min(max(r.maxX + dx, 0.0), 1.0)
    let bottom = min(max(r.maxY + dy, 0.0), 1.0)
    return CGRect(x: left, y: top, width: max(0.01, right - left), height: max(0.01, bottom - top))
  }

  private func iou(_ a: CGRect, _ b: CGRect) -> CGFloat {
    let inter = a.intersection(b)
    if inter.isNull || inter.width <= 0 || inter.height <= 0 { return 0 }
    let interArea = inter.width * inter.height
    let unionArea = a.width * a.height + b.width * b.height - interArea
    return unionArea <= 0 ? 0 : interArea / unionArea
  }
}
