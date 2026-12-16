#ifndef BSPURCHASES_H
#define BSPURCHASES_H

@import Foundation;

// Satın alınan uygulamalar listesi.
// App Store servisi (appstored), hesabın satın alma geçmişini cihazda şu veritabanında tutar:
//   /var/mobile/Library/Caches/com.apple.appstored/storeUser.db  ->  purchase_history_apps tablosu
// BaklavaStore bu dosyanın bir kopyasını okur; Apple sunucusuna bağlanmaz, asıl dosyaya dokunmaz.
// Liste, App Store'daki "Satın Alınanlar" sayfasıyla eşitlenir; boşsa önce orayı bir kez açmak gerekir.
//
// Her öğe: appId, bundleId, name, seller (biliniyorsa), genre (biliniyorsa),
//          purchased (NSDate, biliniyorsa), hidden (BOOL: App Store'da gizlenmiş)

@interface BSPurchases : NSObject

// Listeyi arka planda okur; completion ana thread'de çağrılır.
// En yeni satın alınan üstte. Hata olursa apps nil ve errorMessage dolu gelir.
+ (void)loadPurchasedApps:(void (^)(NSArray<NSDictionary *> *apps, NSString *errorMessage))completion;

@end

#endif /* BSPURCHASES_H */
