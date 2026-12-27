# Mağaza Yayını Metinleri ve Veri Güvenliği Beyanı (Play Store & App Store)

Bu belge, **Google Play Console** ve **Apple App Store Connect** panellerine doğrudan kopyalanıp yapıştırılmaya hazır ürün açıklamalarını ve veri güvenliği anket yanıtlarını içerir.

---

## 1. Mağaza Vitrin Bilgileri (Türkçe)

- **Uygulama Başlığı (30–50 karakter):**
  `AnonimCam: Yüz & Ses Gizleme` *(28 kr - App Store & Play Store uyumlu)*
  veya Play Store tam başlık:
  `AnonimCam — Yüz Anonimleştirme & Gizlilik Kamerası` *(50 kr)*

- **Alt Başlık / Subtitle (App Store - 30 kr sınır):**
  `Çevrimdışı Mozaik & Şifreli Kasa` *(30 kr)*

- **Kısa Açıklama (Google Play - 80 kr sınır):**
  `Canlı kamerada yüzleri anında mozaikleyin, sesi maskeleyin. %100 çevrimdışı kasa.` *(80 kr)*

- **Anahtar Kelimeler (App Store - 100 kr sınır, virgülle ayrılmış):**
  `yüz bulanıklaştırma,mozaik,sansür,gizlilik,kamera,exif temizleme,şifreli galeri,ses değiştirici`

- **Detaylı Mağaza Açıklaması (Play Store & App Store):**
  ```text
  AnonimCam, çekim anında yüzleri ve sesi gerçek zamanlı olarak anonimleştiren, %100 cihaz içi (çevrimdışı) çalışan gizlilik odaklı kamera uygulamasıdır.

  Gazeteciler, saha araştırmacıları, sokak içerik üreticileri, aktivistler ve çocuklarının yüz gizliliğini sosyal medyada korumak isteyen ebeveynler için tasarlanmıştır. Uygulama hiçbir internet izni talep etmez; hiçbir görüntü veya ses verisi cihazınızdan dışarı çıkmaz.

  ÖNE ÇIKAN ÖZELLİKLER:
  • Gerçek Zamanlı GPU Maskeleme: Canlı vizörde yüzleri anında tespit ederek Bulanık (Gaussian Blur), Mozaik (Piksel), Siyah Kutu veya Özel Maske uygular.
  • Seçici Anonimleştirme (Dokun-Aç/Kapat): Kadrajda kendi yüzünüzü açık bırakıp yalnızca arka plandaki diğer kişileri gizlemek için vizördeki yüz kutusuna dokunmanız yeterlidir.
  • Kalıcı Piksel İşleme (Bake-In): Efektler yalnızca ekran önizlemesinde kalmaz; doğrudan fotoğraf ve MP4 video piksellerine kalıcı olarak gömülür.
  • Gerçek Zamanlı Ses Anonimleştirme: Tek dokunuşla mikrofon ses tonunu (pitch-shift) değiştirerek konuşma anlaşılırlığını bozmadan ses kimliğini korur.
  • Otomatik EXIF & Metadata Temizliği: Fotoğraf ve videolardaki GPS konumu, cihaz modeli, lens bilgisi ve çekim tarihi etiketlerini kayıt sırasında sıfırlar.
  • AES-256 Şifreli Gizli Galeri: Çekilen medyalar telefonun genel galerisine düşmez; biyometrik doğrulama (Parmak İzi / Face ID / PIN) ile korunan AES-256-GCM şifreli kasada saklanır.

  %100 ÇEVRİMDIŞI GÜVENCE:
  AnonimCam hesap açmayı gerektirmez, bulut sunucusu kullanmaz, reklam veya analitik izleyici barındırmaz.
  ```

---

## 2. Google Play Console — Veri Güvenliği (Data Safety) Formu Yanıtları

| Soru | Seçilecek Yanıt | Açıklama |
|---|---|---|
| Uygulamanız gerekli kullanıcı veri türlerinden herhangi birini **topluyor** veya **paylaşıyor** mu? | **Hayır (No)** | Uygulamada `INTERNET` izni yoktur; tüm yüz tespiti, ses işleme ve AES-256 şifreleme yerel cihazda yapılır. |
| Uygulamanız reklam kimliği kullanıyor mu? | **Hayır (No)** | Reklam veya izleme SDK'sı bulunmaz. |
| Kategori | **Fotoğrafçılık (Photography)** veya **Araçlar (Tools)** | — |
| Hedef Kitle & İçerik Derecelendirmesi | **PEGI 3 / Everyone** | Kullanıcı etkileşimi, veri paylaşımı veya satın alma içermez. |

---

## 3. Apple App Store Connect — App Privacy & İnceleme Notları

- **Privacy Nutrition Label:**
  - *Do you or your third-party partners collect data from this app?* → **No, we do not collect data from this app.**
- **App Review Information (İnceleme Ekibi İçin Not - İngilizce):**
  ```text
  AnonimCam is a 100% offline, on-device privacy camera app for real-time face blurring/pixelation and voice pitch anonymization.
  - No sign-in or internet connection is required.
  - Camera permission is used to detect face bounding boxes on-device and bake blur/mosaic privacy filters into captured photos/videos.
  - Microphone permission is used to record video audio with an optional real-time pitch-shift voice filter.
  - Face ID / Touch ID is used via LocalAuthentication solely to unlock the user's in-app AES-256 encrypted media vault (can be toggled in Settings -> "Şifreli Galeri Kilidi").
  ```
