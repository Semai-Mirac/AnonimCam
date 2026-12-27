import CoreVideo
import Flutter
import Foundation

/// iOS native video kaydi sirasinda GPU tarafindan islenen CVPixelBuffer karelerini
/// Flutter `Texture(textureId:)` widget'ina thread-safe olarak sunar.
final class FlutterPreviewTexture: NSObject, FlutterTexture {
  private let lock = NSLock()
  private var latestPixelBuffer: CVPixelBuffer?
  private weak var registry: FlutterTextureRegistry?
  private(set) var textureId: Int64 = -1

  init(registry: FlutterTextureRegistry) {
    self.registry = registry
    super.init()
    self.textureId = registry.register(self)
  }

  func update(pixelBuffer: CVPixelBuffer) {
    lock.lock()
    latestPixelBuffer = pixelBuffer
    lock.unlock()

    let id = textureId
    if id >= 0 {
      registry?.textureFrameAvailable(id)
    }
  }

  func copyPixelBuffer() -> Unmanaged<CVPixelBuffer>? {
    lock.lock()
    defer { lock.unlock() }
    guard let buffer = latestPixelBuffer else {
      return nil
    }
    return Unmanaged.passRetained(buffer)
  }

  func releaseTexture() {
    let id = textureId
    textureId = -1
    lock.lock()
    latestPixelBuffer = nil
    lock.unlock()
    if id >= 0 {
      registry?.unregisterTexture(id)
    }
  }
}
