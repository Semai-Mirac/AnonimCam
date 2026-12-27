# Release manifest'inde INTERNET izni olmadığını doğrular.
# Kullanım (proje kökünde):  powershell -File scripts/check_release_manifest.ps1
flutter build apk --release
$sdk = $env:ANDROID_HOME; if (-not $sdk) { $sdk = $env:ANDROID_SDK_ROOT }
$merged = Get-ChildItem -Recurse build\app\intermediates\merged_manifests\release -Filter AndroidManifest.xml | Select-Object -First 1
if (-not $merged) { Write-Error "Birleştirilmiş release manifest bulunamadı."; exit 2 }
if (Select-String -Path $merged.FullName -Pattern 'android.permission.INTERNET' -Quiet) {
  Write-Host "BAŞARISIZ: Release manifest INTERNET izni içeriyor." -ForegroundColor Red; exit 1
}
Write-Host "BAŞARILI: Release manifest'te INTERNET izni yok." -ForegroundColor Green
