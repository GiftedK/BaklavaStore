#ifndef BSIPADETAILVIEWCONTROLLER_H
#define BSIPADETAILVIEWCONTROLLER_H

@import UIKit;
@class BSIPAInfo;

// Bir IPA'nın ayrıntıları (metadata) ve işlemleri: tekrar indir, paylaş, sil
@interface BSIPADetailViewController : UITableViewController
- (instancetype)initWithInfo:(BSIPAInfo *)info;
@end

#endif /* BSIPADETAILVIEWCONTROLLER_H */
