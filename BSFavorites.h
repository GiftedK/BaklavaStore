#ifndef BSFAVORITES_H
#define BSFAVORITES_H

@import Foundation;

// Favori uygulamalar ve favori sürümler.
// Cihazda NSUserDefaults içinde saklanır; değişince BSFavoritesDidChangeNotification gönderilir.
//
// Favori uygulama sözlüğü:  bundleId (zorunlu), name, appId (biliniyorsa), artworkURL (biliniyorsa)
// Favori sürüm sözlüğü:     appId, versionId, version, name, bundleId, artworkURL, added (NSDate)

extern NSString *const BSFavoritesDidChangeNotification;

@interface BSFavorites : NSObject

// Uygulamalar (eklenme sırasına göre, en yeni üstte)
+ (NSArray<NSDictionary *> *)favoriteApps;
+ (BOOL)isFavoriteApp:(NSString *)bundleId;
+ (void)addFavoriteApp:(NSDictionary *)app;
+ (void)removeFavoriteApp:(NSString *)bundleId;
// Var olan kaydı yeni bilgilerle günceller (ör. sonradan öğrenilen appId)
+ (void)updateFavoriteApp:(NSString *)bundleId withInfo:(NSDictionary *)info;

// Sürümler (en yeni eklenen üstte)
+ (NSArray<NSDictionary *> *)favoriteVersions;
+ (NSArray<NSDictionary *> *)favoriteVersionsForAppId:(long long)appId;
+ (BOOL)isFavoriteVersion:(long long)versionId appId:(long long)appId;
+ (void)addFavoriteVersion:(NSDictionary *)version;
+ (void)removeFavoriteVersion:(long long)versionId appId:(long long)appId;

@end

#endif /* BSFAVORITES_H */
