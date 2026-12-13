#import "UIViewController+BSAlerts.h"
#import "BSLocalization.h"
#import <objc/runtime.h>

static const void *kBSProgressKey = &kBSProgressKey;

@implementation UIViewController (BSAlerts)

- (void)bs_showAlert:(NSString *)title message:(NSString *)message
{
	UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
	[alert addAction:[UIAlertAction actionWithTitle:BSL(@"OK") style:UIAlertActionStyleDefault handler:nil]];
	UIViewController *top = self;
	while (top.presentedViewController && !top.presentedViewController.isBeingDismissed) top = top.presentedViewController;
	[top presentViewController:alert animated:YES completion:nil];
}

- (void)bs_showProgress:(NSString *)message
{
	UIAlertController *progress = objc_getAssociatedObject(self, kBSProgressKey);
	NSString *text = [message stringByAppendingString:@"\n\n"];
	if (progress) { progress.message = text; return; }
	progress = [UIAlertController alertControllerWithTitle:BSL(@"Please wait") message:text preferredStyle:UIAlertControllerStyleAlert];
	UIActivityIndicatorView *spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
	spinner.translatesAutoresizingMaskIntoConstraints = NO;
	[spinner startAnimating];
	[progress.view addSubview:spinner];
	[NSLayoutConstraint activateConstraints:@[
		[spinner.centerXAnchor constraintEqualToAnchor:progress.view.centerXAnchor],
		[spinner.bottomAnchor constraintEqualToAnchor:progress.view.bottomAnchor constant:-16]
	]];
	objc_setAssociatedObject(self, kBSProgressKey, progress, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
	[self presentViewController:progress animated:YES completion:nil];
}

- (void)bs_hideProgressThen:(void (^)(void))next
{
	UIAlertController *progress = objc_getAssociatedObject(self, kBSProgressKey);
	objc_setAssociatedObject(self, kBSProgressKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
	if (progress && self.presentedViewController == progress) [self dismissViewControllerAnimated:YES completion:next];
	else if (next) next();
}

- (void)bs_anchorPopover:(UIViewController *)vc toView:(UIView *)view
{
	UIPopoverPresentationController *pop = vc.popoverPresentationController;
	if (!pop) return;
	if (view.window) {
		pop.sourceView = view;
		pop.sourceRect = view.bounds;
	} else {
		pop.sourceView = self.view;
		pop.sourceRect = CGRectMake(CGRectGetMidX(self.view.bounds), CGRectGetMidY(self.view.bounds), 1, 1);
		pop.permittedArrowDirections = 0;
	}
}

@end
