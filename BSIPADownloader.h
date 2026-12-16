#ifndef BSIPADOWNLOADER_H
#define BSIPADOWNLOADER_H

@import Foundation;

// Bir sürümü App Store'a kurmadan, doğrudan IPA dosyası olarak indirir (ipatool'un "download" komutu gibi).
//  1. iTunes'tan o sürümün indirme kaydı alınır (BSiTunesVersions, cihazın App Store hesabıyla)
//  2. Paket Apple'ın dosya sunucusundan indirilir
//  3. İçine DRM dosyaları (SC_Info/*.sinf) ve iTunesMetadata.plist eklenir
//  4. IPA Kütüphanesi'ne (Documents/BaklavaStore/IPAs) kaydedilir
// IPA şifrelidir (FairPlay): sadece bu Apple ID ile giriş yapılmış cihazlarda çalışır.
//
// Aynı anda tek indirme yapılır. Callback'ler ana thread'de çağrılır.

@interface BSIPADownloader : NSObject

+ (BOOL)isDownloading;

// name: dosya adında kullanılır (ör. uygulama adı). version: sürüm numarası (biliniyorsa).
// progress: indirilen / toplam bayt (toplam bilinmiyorsa 0). status: o anki adımın kısa açıklaması.
+ (void)downloadAppId:(long long)appId
            versionId:(long long)versionId
                 name:(NSString *)name
              version:(NSString *)version
               status:(void (^)(NSString *status))status
             progress:(void (^)(long long done, long long total))progress
           completion:(void (^)(NSString *ipaPath, NSString *errorMessage))completion;

// Süren indirmeyi iptal eder (completion "iptal edildi" hatasıyla çağrılır).
+ (void)cancel;

@end

#endif /* BSIPADOWNLOADER_H */
