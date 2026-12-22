# Sarı Zambak (sunucusuz, ücretsiz)

```
supabase/schema.sql   veritabani + oyun mantigi (Supabase SQL Editor'e yapistir)
admin/index.html      log / yonetim sayfasi (tek dosya; GitHub Pages'e koyabilir veya bilgisayarda acabilirsin)
mobile/               Android uygulamasi (Capacitor), oyun mobile/www/ icinde
.github/workflows/    APK'yi bedava derleyen GitHub Actions
```

## 1) Supabase (ucretsiz)
**Bu paketteki proje zaten kuruldu** (tablolar + fonksiyonlar uygulandi, config.js dolu). Asagidaki adimlar sifirdan kurmak icindir.

1. supabase.com'da hesap ac, yeni proje olustur.
2. SQL Editor > `supabase/schema.sql` icerigini yapistir. **Once** dosyadaki `DEGISTIR-BENI` yazisini kendi admin sifrenle degistir (ilk insert satiri). Run.
3. Project Settings > API: "Project URL" ve "anon public" anahtarini kopyala.
Tablolar disaridan kapali; uygulama sadece fonksiyonlari cagirir. Admin sifresi bilinmeden log/sula/can islemi yapilamaz.
(Ucretsiz projeler uzun sure kullanilmazsa duraklatilabilir; Supabase panelinden tek tikla geri acilir.)

## 2) Uygulama
**Hazir APK:** `apk/zambak.apk` (GitHub'da dosyayi ac > Download). Telefonda dogrudan indirme: https://github.com/eg3hxd/Zambak-fl/raw/main/apk/zambak.apk

`mobile/www/config.js` icine URL ve anon anahtari yaz. APK:
- GitHub: repoya yukle > Actions > "Build APK" > Run workflow > `zambak-apk` artifact'i (app-debug.apk).
- Bilgisayar: Android Studio + JDK 17, `cd mobile && sh build-apk.sh`.
Tarayicida denemek icin `mobile/www/index.html`'i bir statik sunucuyla ac (ornek: `cd mobile/www && python3 -m http.server`).

## 3) Log sitesi
`admin/index.html`'i ac: Supabase URL, anon anahtar ve admin sifresini gir. Kullanici listesi (kalan can, son sulama, son gorulme), Sula, + Can, Yeniden baslat ve olay logu. "TEST zaman" dugmeleri gun gecisini denemek icindir; yayinda kullanma.
Admin sifresini sonradan degistirmek: Table Editor > zm_settings > admin_key.

## Notlar
- E-posta dogrulanmaz: baskasinin adresi yazilirsa onun ciceğine girilir.
- Gun, kullanicinin ilk giriste bildirdigi saat dilimine gore bolunur.
