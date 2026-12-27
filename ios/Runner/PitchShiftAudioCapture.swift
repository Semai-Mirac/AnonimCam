import AVFoundation
import CoreMedia
import Foundation

/// AVAudioEngine + AVAudioUnitTimePitch kullanarak mikrofondan canli ses yakalar,
/// opsiyonel gercek zamanli ses tonu degistirme (pitch-shifting) uygular ve
/// AVAssetWriterInput icin CMClockGetHostTimeClock() ile senkron CMSampleBuffer uretir.
final class PitchShiftAudioCapture {
  private let engine = AVAudioEngine()
  private let timePitch = AVAudioUnitTimePitch()
  private let stateLock = NSLock()

  private var isRunning = false
  private var pitchEnabled: Bool
  private(set) var sampleRate: Double = 44_100.0

  var onSampleBuffer: ((CMSampleBuffer) -> Void)?

  init(initialPitchShift: Bool) {
    self.pitchEnabled = initialPitchShift
  }

  func setPitchShiftEnabled(_ enabled: Bool) {
    stateLock.lock()
    pitchEnabled = enabled
    timePitch.pitch = enabled ? Self.anonymizedPitchCents : 0.0
    stateLock.unlock()
  }

  func start() -> Bool {
    stateLock.lock()
    defer { stateLock.unlock() }
    if isRunning { return true }

    do {
      let session = AVAudioSession.sharedInstance()
      try session.setCategory(
        .playAndRecord,
        mode: .videoRecording,
        options: [.defaultToSpeaker, .allowBluetooth, .mixWithOthers]
      )
      try session.setActive(true)

      let inputNode = engine.inputNode
      let inputFormat = inputNode.outputFormat(forBus: 0)
      guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
        return false
      }
      sampleRate = inputFormat.sampleRate

      timePitch.rate = 1.0
      timePitch.pitch = pitchEnabled ? Self.anonymizedPitchCents : 0.0

      engine.attach(timePitch)
      engine.connect(inputNode, to: timePitch, format: inputFormat)
      engine.connect(timePitch, to: engine.mainMixerNode, format: inputFormat)
      // Hoparlorden geri besleme (feedback) olusmamasi icin cikis sesi sifirlanir.
      engine.mainMixerNode.outputVolume = 0.0

      timePitch.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { [weak self] buffer, time in
        self?.handlePCMBuffer(buffer, time: time)
      }

      engine.prepare()
      try engine.start()
      isRunning = true
      return true
    } catch {
      cleanupLocked()
      return false
    }
  }

  func stop() {
    stateLock.lock()
    defer { stateLock.unlock() }
    cleanupLocked()
  }

  private func cleanupLocked() {
    guard isRunning else { return }
    isRunning = false
    timePitch.removeTap(onBus: 0)
    engine.stop()
    engine.detach(timePitch)
  }

  private func handlePCMBuffer(_ buffer: AVAudioPCMBuffer, time: AVAudioTime) {
    let frameCount = Int(buffer.frameLength)
    let channels = Int(buffer.format.channelCount)
    guard frameCount > 0, channels > 0, let floatData = buffer.floatChannelData else {
      return
    }

    // Mono 16-bit signed integer Linear PCM tamponuna donustur
    var pcm16 = [Int16](repeating: 0, count: frameCount)
    if channels == 1 {
      let ch0 = floatData[0]
      for i in 0..<frameCount {
        let clamped = min(max(ch0[i], -1.0), 1.0)
        pcm16[i] = Int16(clamped * 32767.0)
      }
    } else {
      let invCh = 1.0 / Float(channels)
      for i in 0..<frameCount {
        var sum: Float = 0
        for c in 0..<channels {
          sum += floatData[c][i]
        }
        let clamped = min(max(sum * invCh, -1.0), 1.0)
        pcm16[i] = Int16(clamped * 32767.0)
      }
    }

    let pts: CMTime
    if time.isHostTimeValid && time.hostTime > 0 {
      pts = CMClockMakeHostTimeFromSystemUnits(time.hostTime)
    } else {
      pts = CMClockGetTime(CMClockGetHostTimeClock())
    }

    guard let sampleBuffer = Self.makeSampleBuffer(
      pcm16: pcm16,
      sampleRate: buffer.format.sampleRate,
      pts: pts
    ) else {
      return
    }
    onSampleBuffer?(sampleBuffer)
  }

  private static func makeSampleBuffer(
    pcm16: [Int16],
    sampleRate: Double,
    pts: CMTime
  ) -> CMSampleBuffer? {
    let frameCount = pcm16.count
    let byteLength = frameCount * MemoryLayout<Int16>.size

    var asbd = AudioStreamBasicDescription(
      mSampleRate: sampleRate,
      mFormatID: kAudioFormatLinearPCM,
      mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked,
      mBytesPerPacket: 2,
      mFramesPerPacket: 1,
      mBytesPerFrame: 2,
      mChannelsPerFrame: 1,
      mBitsPerChannel: 16,
      mReserved: 0
    )

    var formatDesc: CMAudioFormatDescription?
    let fmtStatus = CMAudioFormatDescriptionCreate(
      allocator: kCFAllocatorDefault,
      asbd: &asbd,
      layoutSize: 0,
      layout: nil,
      magicCookieSize: 0,
      magicCookie: nil,
      extensions: nil,
      formatDescriptionOut: &formatDesc
    )
    guard fmtStatus == noErr, let fmt = formatDesc else { return nil }

    var blockBuffer: CMBlockBuffer?
    let blkStatus = CMBlockBufferCreateWithMemoryBlock(
      allocator: kCFAllocatorDefault,
      memoryBlock: nil,
      blockLength: byteLength,
      blockAllocator: kCFAllocatorDefault,
      customBlockSource: nil,
      offsetToData: 0,
      dataLength: byteLength,
      flags: kCMBlockBufferAssureMemoryNowFlag,
      blockBufferOut: &blockBuffer
    )
    guard blkStatus == kCMBlockBufferNoErr, let blk = blockBuffer else { return nil }

    let copyStatus = pcm16.withUnsafeBytes { rawPtr -> OSStatus in
      guard let base = rawPtr.baseAddress else { return -1 }
      return CMBlockBufferReplaceDataBytes(
        with: base,
        blockBuffer: blk,
        offsetIntoDestination: 0,
        dataLength: byteLength
      )
    }
    guard copyStatus == kCMBlockBufferNoErr else { return nil }

    var sampleBuffer: CMSampleBuffer?
    let sbStatus = CMAudioSampleBufferCreateReadyWithPacketDescriptions(
      allocator: kCFAllocatorDefault,
      dataBuffer: blk,
      formatDescription: fmt,
      sampleCount: CMItemCount(frameCount),
      presentationTimeStamp: pts,
      packetDescriptions: nil,
      sampleBufferOut: &sampleBuffer
    )
    guard sbStatus == noErr else { return nil }
    return sampleBuffer
  }

  /// -380 cent (~ -3.8 yarim ton): ses kimligini gizlerken konusma anlasilirligini korur.
  private static let anonymizedPitchCents: Float = -380.0
}
