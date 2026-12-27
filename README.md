<p align="center">
  <img src="assets/icon/app_icon.png" alt="AnonimCam Logo" width="136" />
</p>

# AnonimCam 🛡️ Real-Time On-Device Face Anonymization Camera

[![Flutter](https://img.shields.io/badge/Flutter-3.x-02569B?logo=flutter&logoColor=white)](https://flutter.dev)
[![Platform](https://img.shields.io/badge/Platforms-Android%20%7C%20iOS-brightgreen)](#)
[![License](https://img.shields.io/badge/License-MIT-blue)](LICENSE)
[![Privacy](https://img.shields.io/badge/Privacy-%25100%20On--Device-10B981)](#)

**AnonimCam**, Android ve iOS cihazlarda tamamen yerel (*on-device*) çalışan, internet izni gerektirmeyen, gizlilik odaklı gerçek zamanlı yüz anonimleştirme, ses maskeleme ve şifreli medya kayıt uygulamasıdır.

---

## ✨ Öne Çıkan Özellikler

- **Gerçek Zamanlı Yüz Maskeleme:** Canlı kamera akışında yüzleri tespit eder ve anında **Bulanık (Gaussian Blur)**, **Mozaik (Piksel)**, **Siyah Kutu** veya **Özel Maske** uygular.
- **Seçici Anonimleştirme (Tap-to-Unmask):** Vizörde belirli bir yüze dokunarak yalnızca o kişinin gizleme efektini anlık olarak açıp kapatabilme.
- **Kalıcı İşleme (Bake-In):** Efektler yalnızca arayüz katmanında kalmaz; doğrudan fotoğraf ve video piksellerine donanım hızlandırmalı (GPU) işlenir (yeşil takip çerçeveleri kayıt dosyasına basılmaz).
- **Kimlik Sızma Koruması & Hız Vektörü Tahminleme:** Yüz kutuları her yönden **%13–14** genişletilir; `Tracking ID` bazlı EMA yumuşatma ve hız vektörü (`velocity vector` + `linear extrapolation`) ile hızlı kafa/kamera hareketlerinde maske yüzün gerisinde kalmaz.
- **Otomatik EXIF & ISO-BMFF Metadata Temizliği:** Fotoğraflardaki `APP1..APP15` / `COM` (EXIF, GPS, XMP, cihaz/lens bilgisi) ve MP4 videolardaki `udta`, `meta`, `©xyz`, `com.apple.quicktime.*` ile `mvhd`/`tkhd`/`mdhd` tarih etiketleri ikili (binary) düzeyde sıfırlanır.
- **AES-256-GCM Şifreli Yerel Kasa:** Çekilen medyalar cihazın genel galerisine düşmez; `1 MiB` akış/parça (*chunked stream*) tabanlı **AES-256-GCM** ile şifrelenir ve biyometrik doğrulama / PIN (`local_auth` + Keystore/Keychain) arkasında saklanır.
- **Gerçek Zamanlı Ses Anonimleştirme:** Kayıt sırasında mikrofon ses perdesini (*pitch-shift*) cihaz içinde değiştirerek konuşmacı kimliğini gizler.
- **Sıfır Ağ İzni:** Release derlemesinde `android.permission.INTERNET` ve `ACCESS_NETWORK_STATE` izinleri manifest birleştirme aşamasında kesin olarak kaldırılır.

---

## 🏗️ Mimari ve Teknoloji Yığını

Uygulama, **Feature-first Clean Architecture** prensibiyle yapılandırılmış olup yüksek performanslı görüntü/ses işleme için donanım hızlandırmalı native katmanlar ile cihaz içi yapay zeka modellerini birleştirir:

```text
                       [ Flutter UI (Riverpod + GoRouter) ]
                                        │
                        ▼ (MethodChannel / EventChannel / Texture)
┌───────────────────────────────────────────────────────────────────────────────┐
│                         NATIVE KARE & SES İŞLEME HATTI                        │
│  • Android (Kotlin): CameraX + OpenGL ES 2.0 (GLSL samplerExternalOES)        │
│    + MediaCodec (H.264 / AAC) + MediaMuxer + PCM Hann-Window PitchShifter     │
│  • iOS (Swift): AVFoundation + CoreImage / Metal + AVAssetWriter              │
│    + AVAudioEngine / AVAudioUnitTimePitch                                     │
└───────────────────────────────────────────────────────────────────────────────┘
                                        ▲
                         │ (Cihaz İçi Yapay Zeka & Takip)
     [ Google ML Kit / Apple Vision (10-15 FPS Throttled + Tracking ID + EMA) ]
                                        │
                                        ▼
       [ İkili EXIF/MP4 Metadata Temizleyici ──► AES-256-GCM Şifreli Kasa ]
```

### Klasör Yapısı

```text
lib/
├── core/
│   ├── constants/        # Uygulama sabitleri ve rota yolları
│   ├── router/           # GoRouter yapılandırması
│   ├── security/         # AES-256-GCM akış şifreleme, Keystore/Keychain, EXIF & MP4 temizleyici
│   └── theme/            # Koyu mod (#0B0F0E / #141B19) ve Glassmorphism bileşenleri
└── features/
    ├── camera/           # Canlı vizör, ML Kit hattı, hız vektörlü FaceTracker, fotoğraf/video kayıt
    ├── vault/            # Biyometrik kilit kapısı, şifreli galeri, RAM içi fotoğraf & güvenli video oynatıcı
    └── settings/         # Tespit modu, kayıt kalitesi (720p/1080p 30/60fps), gizlilik anahtarları
```

### Kullanılan Kütüphaneler

- **Arayüz & Durum Yönetimi:** `flutter_riverpod`, `go_router`, `lucide_icons_flutter`
- **Yapay Zeka & Kamera:** `camera`, `google_mlkit_face_detection` (gömülü model), Apple `Vision`, hız vektörlü özel `FaceTracker`
- **Native Görüntü & Ses Hattı:** OpenGL ES 2.0 / GLSL (`samplerExternalOES`), `MediaCodec` & `MediaMuxer` (Android); `CoreImage` / `Metal`, `AVAssetWriter`, `AVAudioEngine` (iOS)
- **Şifreleme & Güvenlik:** `cryptography` (AES-256-GCM & PBKDF2-HMAC-SHA256), `flutter_secure_storage`, `local_auth`

---

## 🚀 Kurulum ve Çalıştırma

### 1. Gereksinimler
- **Flutter SDK:** 3.24+ (Dart 3.9+)
- **Android:** `minSdk 23` (Android 6.0+), fiziksel cihaz önerilir
- **iOS:** `iOS 15.5+`, Xcode 15+, fiziksel cihaz (ML Kit arm64 simülatör desteklemez)

### 2. Bağımlılıkları Yükleyin
```bash
flutter pub get
```

### 3. Fiziksel Cihazda Çalıştırma
```bash
# Bağlı cihazları listeleyin
flutter devices

# Android / iOS fiziksel cihazda Release modunda çalıştırın
flutter run --release -d <cihaz_id>
```

### 4. Testler ve Gizlilik Doğrulaması
```bash
# Statik analiz ve tüm birim/widget/güvenlik testleri
flutter analyze
flutter test

# Release APK içinde INTERNET izni bulunmadığını doğrulayın (Windows PowerShell)
powershell -File scripts/check_release_manifest.ps1
```

---

## 🛠️ Performans ve Saha Optimizasyonları

1. **Kare Atlama (Throttling) & Alt-Örnekleme:** AI tespiti `isDetecting` kilidiyle saniyede `10–15` kareyle sınırlandırılır ve YUV kareler tek geçişte `~640×360` çözünürlüğe alt-örneklenerek ana arayüz iş parçacığı (`60 FPS`) serbest bırakılır.
2. **Hız Vektörlü İleri Tahminleme (Linear Extrapolation):** Her `Tracking ID` için anlık hız vektörü hesaplanarak çıkarım gecikmesi telafi edilir ve ara karelerde kutu hareket yönünde akıcı şekilde kaydırılır.
3. **Sıfır CPU Renk Dönüşümü:** Video kaydında YUV→RGB dönüşümü ve 9-tap bilinear Gaussian Blur doğrudan GPU üzerinde Android'de `samplerExternalOES`, iOS'ta Metal destekli `CIContext` ile yürütülür.

---

## 📦 Mağaza Yayını ve Gizlilik Belgeleri

- **Gizlilik Politikası (TR / EN):** [`docs/PRIVACY_POLICY.md`](docs/PRIVACY_POLICY.md) ve GitHub Pages'e hazır [`docs/privacy-policy.html`](docs/privacy-policy.html)
- **Play Store & App Store Metinleri ve Veri Güvenliği Beyanı:** [`docs/STORE_LISTING_AND_DATA_SAFETY.md`](docs/STORE_LISTING_AND_DATA_SAFETY.md)
- **İmzalı Paketleme (`.aab` / `.ipa`) Rehberi:** [`docs/RELEASE_PACKAGING_GUIDE.md`](docs/RELEASE_PACKAGING_GUIDE.md)

---

## 📄 Lisans

Bu proje [MIT Lisansı](LICENSE) altında lisanslanmıştır.
