#ifndef BSLIBRARYVIEWCONTROLLER_H
#define BSLIBRARYVIEWCONTROLLER_H

@import UIKit;
@class BSIPAInfo;

// IPA Kütüphanesi ekranı: dışa aktarılan IPA'ların listesi
@interface BSLibraryViewController : UITableViewController
@end

// IPA'nın ikonu (önbellekten, yoksa kurulu uygulamadan, o da yoksa genel ikon)
UIImage *BSIconForIPA(BSIPAInfo *info);

#endif /* BSLIBRARYVIEWCONTROLLER_H */
