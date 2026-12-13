# BaklavaStore 🥮

<img src="icon.png" width="128">

🇬🇧 [English below](#english)

App Store uygulamalarının eski sürümlerini indirmeye yarayan, TrollStore ile kurulan iOS uygulaması.
Nyxian ile cihaz üzerinde derlenmek üzere Objective-C ile yazıldı. Arayüz Türkçe ve İngilizce; cihazın diline göre açılır.

## Ne yapar?

- Cihazdaki kurulu uygulamaları listeler (arama + ikonlar).
- Bir uygulamaya dokununca App Store ID'sini bulur, sonra:
  - **Sürüm listesinden seç** (sürüm geçmişi sunucusundan),
  - **Sürüm ID'sini elle gir**,
  - veya **en güncel sürümü indir**.
- App Store linki ya da uygulama ID'si girerek de indirebilirsin.
- **Uygulama verilerini yedekle ve geri yükle** (Apps Manager benzeri):
  - Bir uygulamaya dokun → **Verileri yedekle**. Belgeler, ayarlar ve kayıtlar yedeklenir (önbellek hariç).
  - Sağ üstteki 📦 **Yedekler** ekranından geri yükle, `.zip` olarak paylaş ya da sil.
  - Yedekler `/var/mobile/Documents/BaklavaStore/Backups` klasöründe durur; Filza ile de görülebilir.
  - Geri yüklemek için uygulamanın kurulu olması gerekir. Sürüm farklıysa uyarı gösterilir.
- **Kurulu uygulamayı IPA olarak dışa aktar:**
  - Bir uygulamaya dokun → **IPA olarak dışa aktar**. Apple sunucularıyla iletişim kurulmaz; IPA cihazdaki uygulamadan üretilir.
  - IPA'lar `/var/mobile/Documents/BaklavaStore/IPAs` klasörüne kaydedilir ve istenirse paylaşılabilir.
  - App Store uygulamaları FairPlay ile şifrelidir; dışa aktarılan IPA da şifreli kalır ve sadece uygulamayı indiren Apple ID ile çalışır.
  - **Kişisel bilgileri temizle** seçeneği, `iTunesMetadata.plist` içindeki Apple ID e-postanı ve adını siler.
- **IPA Kütüphanesi** (sağ üstteki 📚):
  - Dışa aktarılan IPA'ları ikon, sürüm, boyut ve tarihle listeler; ara, sırala, sil.
  - Bir IPA'ya dokununca **ayrıntıları** gösterir: bundle ID, sürüm, minimum iOS, mimari (32/64 bit), şifreleme,
    geliştirici, kategori, App Store ID'si, **sürüm ID'si**, satın alma tarihi. Satıra uzun basınca kopyalanır.
  - Oradan **aynı sürümü App Store'dan tekrar indir**, IPA'yı paylaş (AirDrop dahil) ya da sil.
  - Klasöre elle koyduğun IPA'lar da listelenir.
- **Dil:** Sol üstteki 🌐 menüsünden Türkçe, İngilizce ya da cihaz dili seçilebilir.

> 🔒 **Gizlilik notu:** Yedekleme özelliği için BaklavaStore'un tüm uygulama verilerine erişim izni vardır
> (TrollStore kurulumda bunu "unsandboxed" ve "Accessible Containers" uyarılarıyla gösterir).
> BaklavaStore verileri hiçbir yere göndermez; yedekler sadece cihazında,
> `/var/mobile/Documents/BaklavaStore/Backups` klasöründe tutulur. Kod açık kaynaktır, isteyen doğrulayabilir.
>
> Yedekler ve IPA'lar senin hesabına ait bilgiler ve satın alımlar içerebilir; sadece kendi cihazlarında kullan.


Apple ID girişi yoktur: indirme, cihazda App Store'a zaten giriş yapılmış hesapla yapılır.
Sadece o hesabın daha önce "satın aldığı" (ücretsiz dahil) uygulamaların eski sürümleri inebilir.

## Dosyalar

| Dosya | Görevi |
|---|---|
| `Main.m`, `AppDelegate.*`, `SceneDelegate.*` | Uygulama başlangıcı |
| `BSRootViewController.*` | Ana ekran: indirme butonu, kurulu uygulamalar, uygulama işlemleri |
| `BSVersionPickerViewController.*` | Sürüm seçme ekranı |
| `BSStore.*` | App Store araması, sürüm listesi, indirme isteği |
| `BSBackup.*` | Uygulama verilerini yedekleme ve geri yükleme |
| `BSBackupsViewController.*` | Yedekler ekranı |
| `BSIPAExport.*` | Kurulu uygulamayı IPA olarak dışa aktarma, şifreleme kontrolü |
| `BSZip.*` | Zip oluşturucu (yedek paylaşma ve IPA için, ZIP64 destekli) |
| `BSZipReader.*` | Zip okuyucu (IPA'ların içine bakmak için; deflate ve ZIP64 destekli) |
| `BSMachO.*` | Çalıştırılabilir dosyadan mimari ve şifreleme bilgisi |
| `BSIPALibrary.*` | IPA Kütüphanesi: IPA'ları tarama, bilgileri okuma, önbellek |
| `BSLibraryViewController.*` | Kütüphane ekranı |
| `BSIPADetailViewController.*` | IPA ayrıntıları ekranı |
| `BSLocalization.*` | Çok dil desteği |
| `UIViewController+BSAlerts.*` | Ortak uyarı pencereleri |
| `BSPrivate.h` | Gizli Apple API bildirimleri (StoreKitUI, LSApplicationWorkspace) |
| `entitlements.plist` | TrollStore için gereken izinler |
| `package.sh` | ldid ile imzalayıp `.tipa` yapan betik (alternatif) |
| `Config/` | Nyxian proje ayarları |
| `Resources/` | Uygulama ikonları ve dil dosyaları (uygulamanın içine kopyalanır) |

### Çeviri yapmak
Koddaki metinler İngilizcedir; diğer diller `Resources/Localizable-<dil>.strings` dosyalarındadır.
Yeni bir dil eklemek için `Localizable-tr.strings` dosyasını örneğin `Localizable-id.strings` (Endonezyaca) adıyla kopyala
ve tırnak içindeki sağ tarafları çevir. Kod bilmek gerekmez; `%@`, `%lu` gibi işaretleri olduğu gibi bırak.

Gizli framework'lere **link edilmez**; `StoreKitUI` çalışma anında `dlopen` ile yüklenir.
Bu yüzden Nyxian'da ek linker ayarı gerekmez.

## Hızlı kurulum

### TrollStore / TrollStore Lite
[Releases](../../releases) sayfasından `BaklavaStore.tipa` dosyasını indir ve TrollStore ile kur.

### Jailbreak (Sileo / Zebra)
Paket yöneticine şu kaynağı ekle:

```
https://turkarsivcies.github.io/repo/
```

Ardından **BaklavaStore**'u ara ve kur. Rootless (Dopamine, palera1n) ve rootful jailbreak'ler desteklenir; paket yöneticin uygun olanı kendisi seçer.
İstersen `.deb` dosyalarını [Releases](../../releases) sayfasından indirip Filza ile de kurabilirsin:
- `iphoneos-arm64` → rootless
- `iphoneos-arm` → rootful

> TrollStore sürümüyle jailbreak sürümünü aynı anda kurma; ikisi aynı uygulamadır.

## Kendin derlemek (bilgisayarsız)

### 1. Derleme — Nyxian
1. Bu depoyu zip olarak indir (Code → Download ZIP) ya da proje klasörünü zip'le.
2. Nyxian → Projects → **içe aktar** düğmesi → zip'i seç.
3. Projeyi aç → **⋯ → Export**. Çıkan `.ipa`'yı TrollStore olan cihaza gönder.

### 2. İmzalama — NewTerm (jailbreak + `ldid`)
Nyxian, Apple'ın özel izinlerini (entitlements) ekleyemez; bunu `ldid` yapar.
`.ipa`'yı `/var/mobile/Documents/BaklavaStore.ipa` olarak koy, `entitlements.plist`'i de aynı klasöre kopyala, sonra:

```sh
rm -rf /var/mobile/bs && mkdir /var/mobile/bs && cd /var/mobile/bs
unzip -q /var/mobile/Documents/BaklavaStore.ipa
ldid -S/var/mobile/Documents/entitlements.plist Payload/BaklavaStore.app/BaklavaStore
zip -qr /var/mobile/Documents/BaklavaStore.tipa Payload && echo TAMAM
```

> Not: Filza ile açılan klasörler root'a ait olabilir ve `ldid` yazamaz (`_assert(): open()` hatası).
> Bu yüzden işlemi `mobile` kullanıcısına ait `/var/mobile/bs` klasöründe yapıyoruz.

### 3. Kurulum
`BaklavaStore.tipa` → Filza'da Paylaş → **TrollStore Lite** → Install.

## Bilinen sınırlamalar

- Sürüm listesi üçüncü taraf bir sunucudan gelir (`apis.bilin.eu.org`); kapalıysa elle ID gir.
- Uygulama zaten kuruluysa, eski sürümü indirmeden önce silmen gerekebilir.
- İndirme isteği gönderildikten sonra ilerleme ana ekranda görünür; uygulama içinde takip edilmez.

## Sürüm geçmişi

- **1.3:** IPA Kütüphanesi ve IPA ayrıntıları (metadata). İngilizce dil desteği.
- **1.2:** Uygulama verilerini yedekleme, geri yükleme ve zip olarak paylaşma. Kurulu uygulamayı IPA olarak dışa aktarma.
- **1.1:** Jailbreak için `.deb` desteği ve Sileo/Zebra deposu (`https://turkarsivcies.github.io/repo/`).
- **1.0:** İlk sürüm. App Store uygulamalarının eski sürümlerini indirme.

## Lisans ve teşekkür

GPL-3.0. İndirme yöntemi [MuffinStore](https://github.com/mineek/MuffinStore) (Mineek) projesinden alınmıştır.

---

## English

BaklavaStore is an iOS app for TrollStore and jailbroken devices that downloads **older versions of App Store apps**.
It is written in Objective-C and built entirely on-device with Nyxian. The UI is available in English and Turkish.

**Features**
- ⏪ **Download older versions** of App Store apps: pick from a version list, enter a version ID manually, or get the latest version.
- 💾 **Back up & restore app data**: keep your saves and settings when you downgrade. Backups can be shared as `.zip`.
- 📦 **Export installed apps as IPA**: done fully on-device, no communication with Apple servers.
  An optional mode removes your Apple ID email and name from `iTunesMetadata.plist`.
- 📚 **IPA Library**: browse your exported IPAs and view their details (bundle ID, minimum iOS, architecture,
  encryption, App Store ID, version ID…). Re-download the same version from the App Store, share (AirDrop) or delete.
- 🌐 **Languages**: English and Turkish. Choose from the globe menu or follow the device language.

**Notes**
- Downloads use the Apple ID already signed in to the App Store on your device; there is no login inside the app.
  Only apps your account has "purchased" (including free ones) can be downloaded.
- App Store apps are FairPlay encrypted, so exported IPAs only work with the Apple ID that downloaded them.
- Backups and IPAs may contain your account data and purchases. Use them only on your own devices.
- Requires iOS 15 or later.

**Install**
- TrollStore: download `BaklavaStore.tipa` from [Releases](../../releases).
- Jailbreak (rootless & rootful): add `https://turkarsivcies.github.io/repo/` to Sileo or Zebra.

**Translations**: copy `Resources/Localizable-tr.strings` to `Localizable-<language code>.strings`
and translate the right-hand side of each line. Pull requests are welcome!

License: GPL-3.0. The download method comes from [MuffinStore](https://github.com/mineek/MuffinStore) by Mineek.
