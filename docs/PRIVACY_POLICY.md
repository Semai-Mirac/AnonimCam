# AnonimCam Gizlilik Politikası / Privacy Policy

**Son Güncelleme / Last Updated:** 24 Aralık 2026

---

## 🇹🇷 Türkçe Gizlilik Politikası

### 1. Genel Bakış ve Temel Taahhüt
**AnonimCam**, kullanıcı gizliliğini tasarımının merkezine koyan, **%100 cihaz içi (*on-device*)** çalışan gerçek zamanlı yüz ve ses anonimleştirme kamerasıdır. Uygulamanın üretim (*Release*) sürümünde **internet erişim izni (`android.permission.INTERNET`) dahi bulunmaz**.

> **Özet:** AnonimCam hiçbir kişisel veriyi, biyometrik yüz verisini, ses kaydını, fotoğrafı, videoyu veya kullanım istatistiğini sunuculara göndermez, toplamaz, saklamaz ve üçüncü taraflarla paylaşmaz.

### 2. Toplanan Veriler
AnonimCam geliştiricisi tarafından **hiçbir veri toplanmaz**:
- **Kişisel Kimlik Bilgileri:** Hesap oluşturma, e-posta, telefon numarası veya giriş zorunluluğu yoktur.
- **Yüz ve Görüntü Verileri:** Yüz tespiti cihaz üzerindeki gömülü yapay zeka modelleriyle anlık olarak RAM'de gerçekleştirilir. Yüz haritaları (*face embeddings/landmarks*) oluşturulmaz, kaydedilmez ve dışarı aktarılmaz.
- **Analitik ve Çökme Raporları:** Uygulamada üçüncü taraf analitik SDK'sı, reklam ağı veya izleyici (*tracker*) yer almaz.

### 3. Cihaz İzinleri ve Kullanım Amaçları
Uygulama yalnızca temel işlevlerini cihaz içinde yerine getirmek için aşağıdaki işletim sistemi izinlerini talep eder:
1. **Kamera (`CAMERA` / `NSCameraUsageDescription`):** Canlı görüntü akışında yüzleri tespit edip bulanıklaştırma, mozaik, siyah kutu veya maske efektlerini gerçek zamanlı olarak piksellere işlemek için kullanılır.
2. **Mikrofon (`RECORD_AUDIO` / `NSMicrophoneUsageDescription`):** Yalnızca video kaydı sırasında sesi kaydetmek ve isteğe bağlı cihaz içi ses tonu değiştirme (*pitch-shifting*) filtresini uygulamak için kullanılır.
3. **Biyometrik Doğrulama (`USE_BIOMETRIC` / `NSFaceIDUsageDescription`):** Yalnızca kullanıcının uygulama içi şifreli **Gizli Galeri** kasasına erişimini doğrulamak için işletim sisteminin yerleşik `LocalAuthentication` / `BiometricPrompt` arayüzünü çağırır. Biyometrik veriye uygulama hiçbir zaman erişemez.

### 4. Konum Verileri ve Otomatik EXIF / Metadata Temizliği
AnonimCam konum izni talep etmez ve konum verisi toplamaz. Aksine, çekilen fotoğraf ve videolardaki **EXIF, XMP, GPS koordinatları, cihaz modeli, lens bilgisi ve çekim tarihi (`mvhd` / `udta` / `QuickTime`)** etiketlerini kayıt aşamasında otomatik olarak temizler.

### 5. Yerel Depolama ve AES-256 Şifreleme
Çekilen fotoğraf ve videolar cihazın genel galerisine otomatik olarak kaydedilmez. Tüm medya dosyaları uygulamanın izole alanı (*App Sandbox*) içinde **AES-256-GCM** standardıyla şifrelenerek saklanır; şifreleme anahtarı donanım destekli **Android Keystore** veya **iOS Keychain** üzerinde tutulur. Kullanıcı yalnızca kendi isteğiyle **Paylaş** veya **Dışa Aktar** komutunu kullandığında, metadata'sı temizlenmiş kopyayı dışarı aktarır. Uygulama cihazdan kaldırıldığında şifreli kasa ve anahtarlar kalıcı olarak silinir.

### 6. Çocukların Gizliliği
AnonimCam hiçbir yaş grubundan kişisel veri toplamadığı için çocukların gizliliğini riske atacak herhangi bir veri işleme veya profilleme faaliyeti yürütmez.

### 7. İletişim
Gizlilik politikasıyla ilgili sorularınız için proje deposu (*GitHub Issues*) üzerinden iletişime geçebilirsiniz.

---

## 🇬🇧 Privacy Policy (English)

### 1. Core Privacy Commitment
**AnonimCam** is a **100% on-device, offline** real-time face and voice anonymization camera. The production (*Release*) build of AnonimCam **does not even request `INTERNET` permission**.

> **Summary:** AnonimCam does not collect, transmit, store on external servers, or share any personal data, biometric face templates, audio recordings, photos, videos, or telemetry with the developer or any third party.

### 2. Data Collection
**Zero data is collected:**
- **No Accounts or Identifiers:** No sign-up, login, advertising ID, or device fingerprinting is used.
- **Face Detection Processing:** Face bounding boxes are detected locally in volatile memory (RAM) solely to apply real-time visual anonymization (Blur, Mosaic, Black Box, or Mask) directly onto pixels. No facial recognition or biometric templates are generated, stored, or transmitted.
- **No Analytics or Ads:** AnonimCam contains zero third-party analytics, crash-reporting SDKs, or advertising frameworks.

### 3. Device Permissions
1. **Camera:** Used exclusively on-device to capture frames and bake face anonymization effects directly into photo and video pixels.
2. **Microphone:** Used exclusively during video recording to capture audio and optionally apply real-time on-device voice pitch-shifting.
3. **Biometrics (Face ID / Touch ID / Fingerprint):** Used solely via OS-level `LocalAuthentication` to unlock the encrypted in-app Vault. Biometric credentials never leave the OS Secure Enclave / Keystore.

### 4. Location & Metadata Scrubbing
AnonimCam never requests location permissions. Furthermore, it actively strips **EXIF, GPS, device model, lens data, and creation timestamps** from captured JPEG photos and MP4 videos.

### 5. Local AES-256-GCM Encrypted Storage
Captured media is never automatically exposed to the public photo gallery. Files are encrypted inside the app sandbox using **AES-256-GCM**, with the 256-bit master key stored in **Android Keystore** / **iOS Keychain**. Uninstalling the app permanently removes all vault files and encryption keys from the device.
