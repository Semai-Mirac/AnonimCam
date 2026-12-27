# İmzalı Paketleme ve Yayın Rehberi (Android `.aab` & iOS `.ipa`)

---

## 1. Android — Google Play Store (`.aab`) Paketleme Adımları

### Adım 1: Upload Keystore Oluşturma
Terminalde proje kök dizinindeyken aşağıdaki komutu çalıştırarak üretim imzalama anahtarını oluşturun:

```powershell
keytool -genkey -v -keystore android/app/upload-keystore.jks -storetype JKS -keyalg RSA -keysize 2048 -validity 10000 -alias upload
```

### Adım 2: `android/key.properties` Dosyasını Tanımlama
Hazırlanan örnek dosyayı [`android/key.properties.example`](../android/key.properties.example) kopyalayarak `android/key.properties` adıyla kaydedin ve şifrelerinizi girin:

```properties
storePassword=SIZIN_KEYSTORE_SIFRENIZ
keyPassword=SIZIN_ANAHTAR_SIFRENIZ
keyAlias=upload
storeFile=upload-keystore.jks
```
> **Not:** [`android/app/build.gradle.kts`](../android/app/build.gradle.kts) bu dosyayı otomatik okur; `.gitignore` sayesinde anahtar dosyaları Git'e yüklenmez.

### Adım 3: Release İzin ve Test Kontrolü
```powershell
flutter analyze
flutter test
powershell -File scripts/check_release_manifest.ps1
```
*(Script çıktısında `BAŞARILI: Release manifest'te INTERNET izni yok.` mesajını doğrulayın.)*

### Adım 4: İmzalı App Bundle (`.aab`) Üretme
```powershell
flutter build appbundle --release
```
Üretilen mağaza paketi şu konumda yer alır:
`build/app/outputs/bundle/release/app-release.aab`

---

## 2. iOS — Apple App Store (`.ipa`) Paketleme Adımları (macOS + Xcode)

### Adım 1: CocoaPods Bağımlılıklarını Kurun
```bash
flutter pub get
cd ios
pod install --repo-update
cd ..
```

### Adım 2: Xcode İmzalama ve Bundle ID Yapılandırması
1. `ios/Runner.xcworkspace` dosyasını Xcode ile açın (**`.xcodeproj` değil, `.xcworkspace` açılmalıdır**).
2. **Runner > Signing & Capabilities** sekmesinden Apple Developer hesabınızı (**Team**) seçin ve benzersiz **Bundle Identifier** (`com.anonimcam.app` vb.) tanımlayın.
3. Minimum dağıtım hedefinin (`iOS Deployment Target`) **15.5** olduğunu doğrulayın.
4. `Info.plist` içindeki Türkçe kamera (`NSCameraUsageDescription`), mikrofon (`NSMicrophoneUsageDescription`) ve Face ID (`NSFaceIDUsageDescription`) metinleri hazır durumdadır.

### Adım 3: Arşivleme ve App Store Connect'e Gönderim
```bash
flutter build ipa --release
```
veya Xcode menüsünden **Any iOS Device (arm64)** seçiliyken **Product > Archive** adımını çalıştırıp **Distribute App > App Store Connect** ile yükleyin.

---

## 3. Yayın Öncesi Son Kontrol Listesi

- [ ] `Ayarlar > Geliştirici > Performans Göstergesi` mağaza ekran görüntüleri alınırken kapalı konuma getirildi mi? *(İsterseniz varsayılan değer `app_settings.dart` içinde `debugHud = false` yapılabilir.)*
- [ ] `docs/privacy-policy.html` GitHub Pages veya kendi alan adınızda yayınlanıp mağaza formuna eklendi mi?
- [ ] Fiziksel cihazda fotoğraf çekimi, 30 sn sesli/anonim sesli video kaydı, kasa biyometrik kilidi ve dışa aktarılan dosyada EXIF temizliği doğrulandı mı?
