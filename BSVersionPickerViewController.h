#ifndef BSVERSIONPICKERVIEWCONTROLLER_H
#define BSVERSIONPICKERVIEWCONTROLLER_H

@import UIKit;

// Seçilen sürüm: bundle_version, external_identifier
typedef void (^BSVersionPickerCompletion)(NSDictionary *selectedVersion);

@interface BSVersionPickerViewController : UITableViewController
// appInfo: appId (zorunlu, favoriler için), name, bundleId, artworkURL
- (instancetype)initWithVersions:(NSArray<NSDictionary *> *)versions
                         appInfo:(NSDictionary *)appInfo
                      completion:(BSVersionPickerCompletion)completion;
// Listenin nereden geldiğini anlatan not (listenin altında gösterilir)
@property (nonatomic, copy) NSString *sourceNote;
@end

#endif /* BSVERSIONPICKERVIEWCONTROLLER_H */
