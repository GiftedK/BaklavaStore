#ifndef BSPURCHASESVIEWCONTROLLER_H
#define BSPURCHASESVIEWCONTROLLER_H

@import UIKit;

// Satın alınan uygulamalar ekranı: arama, kurulu/kurulu değil bilgisi, favorilere ekleme.
// Bir uygulamaya dokununca onSelect çağrılır (ana ekran sürüm seçme menüsünü açar).
@interface BSPurchasesViewController : UITableViewController
@property (nonatomic, copy) void (^onSelect)(NSDictionary *app, UIView *sourceView);
@end

#endif /* BSPURCHASESVIEWCONTROLLER_H */
