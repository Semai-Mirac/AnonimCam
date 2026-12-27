import CoreImage
import CoreVideo
import Foundation
import Metal

/// CoreImage + Metal tabanli GPU yuz anonimlestirme isleyicisi.
/// Efektler:
///  0 = Gaussian Blur (CIGaussianBlur)
///  1 = Mozaik (CIPixellate)
///  2 = Siyah Kutu
///  3 = Maske (koyu yuzey + vizor cizgileri)
/// Yesil takip cerceveleri ASLA piksel verisine islenmez.
final class FaceEffectRenderer {
  private let ciContext: CIContext

  init() {
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let options: [CIContextOption: Any] = [
      .workingColorSpace: colorSpace,
      .outputColorSpace: colorSpace,
      .cacheIntermediates: false,
    ]
    if let device = MTLCreateSystemDefaultDevice() {
      ciContext = CIContext(mtlDevice: device, options: options)
    } else {
      ciContext = CIContext(options: options)
    }
  }

  /// Giris piksel tamponunu dikey (targetSize: width <= height) boyuta hizalar,
  /// yuz bolgelerine secili efekti uygular ve `outputBuffer` icine GPU ile yazar.
  func render(
    inputBuffer: CVPixelBuffer,
    to outputBuffer: CVPixelBuffer,
    targetSize: CGSize,
    faces: [SIMD4<Float>],
    effect: Int,
    intensity: Float,
    isFrontCameraFallbackMirror: Bool
  ) {
    var image = CIImage(cvPixelBuffer: inputBuffer)

    // Eger kamera baglantisi donanim seviyesinde portrait dondurmediyse (width > height),
    // goruntuyu dikey konuma cevir ve hedef cozunurluge olcekle.
    if image.extent.width > image.extent.height {
      image = image.oriented(isFrontCameraFallbackMirror ? .leftMirrored : .right)
    }

    let srcExtent = image.extent
    if srcExtent.origin.x != 0 || srcExtent.origin.y != 0 {
      image = image.transformed(
        by: CGAffineTransform(translationX: -srcExtent.origin.x, y: -srcExtent.origin.y)
      )
    }

    // Aspect-fill ile tam targetSize (orn. 1080x1920) icine oturt
    let curW = max(image.extent.width, 1)
    let curH = max(image.extent.height, 1)
    if abs(curW - targetSize.width) > 1 || abs(curH - targetSize.height) > 1 {
      let scale = max(targetSize.width / curW, targetSize.height / curH)
      let scaledW = curW * scale
      let scaledH = curH * scale
      let dx = (targetSize.width - scaledW) * 0.5
      let dy = (targetSize.height - scaledH) * 0.5
      image = image
        .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        .transformed(by: CGAffineTransform(translationX: dx, y: dy))
        .cropped(to: CGRect(origin: .zero, size: targetSize))
    }

    let fullRect = CGRect(origin: .zero, size: targetSize)
    let clampedIntensity = CGFloat(min(max(intensity, 0.0), 1.0))
    let clampedEffect = min(max(effect, 0), 3)

    for f in faces.prefix(12) {
      // Ust-sol normalize [0..1] -> CoreImage alt-sol piksel koordinati
      let left = CGFloat(f.x) * targetSize.width
      let right = CGFloat(f.z) * targetSize.width
      let top = CGFloat(f.y)
      let bottom = CGFloat(f.w)

      let rectW = right - left
      let rectH = CGFloat(bottom - top) * targetSize.height
      let rectY = (1.0 - CGFloat(bottom)) * targetSize.height
      let faceRect = CGRect(x: left, y: rectY, width: rectW, height: rectH)
        .intersection(fullRect)
        .integral

      if faceRect.isNull || faceRect.width < 4 || faceRect.height < 4 {
        continue
      }

      switch clampedEffect {
      case 0:
        image = applyGaussianBlur(to: image, faceRect: faceRect, fullRect: fullRect, intensity: clampedIntensity)
      case 1:
        image = applyPixellate(to: image, faceRect: faceRect, fullRect: fullRect, intensity: clampedIntensity)
      case 2:
        image = applyBlackBox(to: image, faceRect: faceRect, intensity: clampedIntensity)
      default:
        image = applyMask(to: image, faceRect: faceRect, intensity: clampedIntensity)
      }
    }

    ciContext.render(
      image,
      to: outputBuffer,
      bounds: fullRect,
      colorSpace: CGColorSpaceCreateDeviceRGB()
    )
  }

  private func applyGaussianBlur(
    to image: CIImage,
    faceRect: CGRect,
    fullRect: CGRect,
    intensity: CGFloat
  ) -> CIImage {
    let minSide = min(faceRect.width, faceRect.height)
    let sigma = Double(max(6.0, minSide * (0.06 + 0.14 * intensity)))
    let blurred = image
      .clampedToExtent()
      .applyingGaussianBlur(sigma: sigma)
      .cropped(to: faceRect)
    return blurred.composited(over: image).cropped(to: fullRect)
  }

  private func applyPixellate(
    to image: CIImage,
    faceRect: CGRect,
    fullRect: CGRect,
    intensity: CGFloat
  ) -> CIImage {
    let cells = 14.0 - 9.0 * intensity // yogunluk arttikca daha buyuk mozaik blogu
    let scale = max(8.0, faceRect.width / max(cells, 4.0))
    guard
      let filter = CIFilter(
        name: "CIPixellate",
        parameters: [
          kCIInputImageKey: image.clampedToExtent(),
          kCIInputScaleKey: scale,
          kCIInputCenterKey: CIVector(x: faceRect.midX, y: faceRect.midY),
        ]
      ),
      let output = filter.outputImage
    else {
      return applyBlackBox(to: image, faceRect: faceRect, intensity: intensity)
    }
    return output.cropped(to: faceRect).composited(over: image).cropped(to: fullRect)
  }

  private func applyBlackBox(
    to image: CIImage,
    faceRect: CGRect,
    intensity: CGFloat
  ) -> CIImage {
    let alpha = 0.88 + 0.12 * intensity
    let box = CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: alpha))
      .cropped(to: faceRect)
    return box.composited(over: image)
  }

  private func applyMask(
    to image: CIImage,
    faceRect: CGRect,
    intensity: CGFloat
  ) -> CIImage {
    let alpha = 0.92 + 0.08 * intensity
    // #141B19 koyu yuzey + #B8C7C1 notr vizor cizgileri (yesil takip cercevesi yok)
    let surfaceColor = CIColor(red: 0.078, green: 0.106, blue: 0.098, alpha: alpha)
    let strokeColor = CIColor(red: 0.722, green: 0.780, blue: 0.757, alpha: 1.0)

    var out = CIImage(color: surfaceColor).cropped(to: faceRect).composited(over: image)

    let eyeY = faceRect.minY + faceRect.height * 0.56
    let eyeH = max(3.0, faceRect.height * 0.06)
    let eyeW = max(6.0, faceRect.width * 0.18)

    let leftEye = CGRect(
      x: faceRect.minX + faceRect.width * 0.24,
      y: eyeY - eyeH * 0.5,
      width: eyeW,
      height: eyeH
    ).intersection(faceRect)

    let rightEye = CGRect(
      x: faceRect.minX + faceRect.width * 0.58,
      y: eyeY - eyeH * 0.5,
      width: eyeW,
      height: eyeH
    ).intersection(faceRect)

    let stroke = CIImage(color: strokeColor)
    if !leftEye.isNull && leftEye.width > 1 {
      out = stroke.cropped(to: leftEye).composited(over: out)
    }
    if !rightEye.isNull && rightEye.width > 1 {
      out = stroke.cropped(to: rightEye).composited(over: out)
    }

    // Ince ic cerceve aksani
    let insetRect = faceRect.insetBy(dx: faceRect.width * 0.15, dy: faceRect.height * 0.12)
    let barThickness = max(2.0, faceRect.width * 0.018)
    if insetRect.width > 8 && insetRect.height > 8 {
      let topBar = CGRect(x: insetRect.minX, y: insetRect.maxY - barThickness, width: insetRect.width, height: barThickness)
      let bottomBar = CGRect(x: insetRect.minX, y: insetRect.minY, width: insetRect.width, height: barThickness)
      out = stroke.cropped(to: topBar).composited(over: out)
      out = stroke.cropped(to: bottomBar).composited(over: out)
    }
    return out
  }
}
