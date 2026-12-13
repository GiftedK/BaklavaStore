#ifndef UIVIEWCONTROLLER_BSALERTS_H
#define UIVIEWCONTROLLER_BSALERTS_H

@import UIKit;

// Ekranlarda ortak kullanılan uyarı ve "Lütfen bekle" pencereleri
@interface UIViewController (BSAlerts)
- (void)bs_showAlert:(NSString *)title message:(NSString *)message;
- (void)bs_showProgress:(NSString *)message;
- (void)bs_hideProgressThen:(void (^)(void))next;
// iPad'de açılır menülerin nereden çıkacağını ayarlar
- (void)bs_anchorPopover:(UIViewController *)vc toView:(UIView *)view;
@end

#endif /* UIVIEWCONTROLLER_BSALERTS_H */
