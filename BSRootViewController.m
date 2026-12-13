#import "BSRootViewController.h"
#import "BSLocalization.h"
#import "BSVersionPickerViewController.h"
#import "BSStore.h"
#import "BSBackup.h"
#import "BSBackupsViewController.h"
#import "BSIPAExport.h"
#import "BSLibraryViewController.h"
#import "BSPrivate.h"

@interface UIImage (BSPrivate)
+ (UIImage *)_applicationIconImageForBundleIdentifier:(NSString *)bundleIdentifier format:(int)format scale:(CGFloat)scale;
@end

typedef NS_ENUM(NSInteger, BSSection) {
	BSSectionDownload = 0,
	BSSectionInstalled,
	BSSectionCount
};

@interface BSRootViewController () <UISearchResultsUpdating>
@property (nonatomic, copy) NSArray<NSDictionary *> *apps;      // @{name, bundleId}
@property (nonatomic, copy) NSArray<NSDictionary *> *filteredApps;
@property (nonatomic, strong) NSCache *iconCache;
@property (nonatomic, strong) UISearchController *searchController;
@property (nonatomic, strong) UIAlertController *progressAlert;
@end

@implementation BSRootViewController

- (instancetype)init
{
	return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)viewDidLoad
{
	[super viewDidLoad];
	self.title = @"BaklavaStore";
	self.iconCache = [NSCache new];
	UIBarButtonItem *backups = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"archivebox"] style:UIBarButtonItemStylePlain target:self action:@selector(showBackups)];
	backups.accessibilityLabel = BSL(@"Backups");
	UIBarButtonItem *library = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"books.vertical"] style:UIBarButtonItemStylePlain target:self action:@selector(showLibrary)];
	library.accessibilityLabel = BSL(@"Library");
	self.navigationItem.rightBarButtonItems = @[backups, library];
	self.navigationItem.leftBarButtonItem = [self languageButton];
	[self.tableView registerClass:[UITableViewCell class] forCellReuseIdentifier:@"Cell"];

	self.searchController = [[UISearchController alloc] initWithSearchResultsController:nil];
	self.searchController.searchResultsUpdater = self;
	self.searchController.obscuresBackgroundDuringPresentation = NO;
	self.searchController.searchBar.placeholder = BSL(@"Search installed apps");
	self.navigationItem.searchController = self.searchController;
	self.definesPresentationContext = YES;

	self.refreshControl = [UIRefreshControl new];
	[self.refreshControl addTarget:self action:@selector(reloadApps) forControlEvents:UIControlEventValueChanged];

	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(reloadApps) name:UIApplicationWillEnterForegroundNotification object:nil];
	[self reloadApps];
}

#pragma mark - Kurulu uygulamalar

- (void)reloadApps
{
	NSMutableArray *list = [NSMutableArray array];
	id workspace = [NSClassFromString(@"LSApplicationWorkspace") defaultWorkspace];

	void (^addProxy)(LSApplicationProxy *) = ^(LSApplicationProxy *proxy) {
		NSString *bundleId = proxy.bundleIdentifier;
		if (bundleId.length == 0 || [bundleId hasPrefix:@"com.apple."]) return;
		[list addObject:@{@"name": proxy.localizedName ?: bundleId, @"bundleId": bundleId}];
	};

	if ([workspace respondsToSelector:@selector(enumerateApplicationsOfType:block:)]) {
		// 0 = kullanıcı uygulamaları
		[workspace enumerateApplicationsOfType:0 block:addProxy];
	} else if ([workspace respondsToSelector:@selector(allInstalledApplications)]) {
		for (LSApplicationProxy *proxy in [workspace allInstalledApplications]) addProxy(proxy);
	}

	[list sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
		return [a[@"name"] localizedCaseInsensitiveCompare:b[@"name"]];
	}];
	self.apps = list;
	[self updateSearchResultsForSearchController:self.searchController];
	[self.refreshControl endRefreshing];
}

- (void)updateSearchResultsForSearchController:(UISearchController *)searchController
{
	NSString *query = searchController.searchBar.text;
	if (query.length == 0) {
		self.filteredApps = self.apps;
	} else {
		NSPredicate *p = [NSPredicate predicateWithFormat:@"name CONTAINS[cd] %@ OR bundleId CONTAINS[cd] %@", query, query];
		self.filteredApps = [self.apps filteredArrayUsingPredicate:p];
	}
	[self.tableView reloadData];
}

- (UIImage *)iconForBundleId:(NSString *)bundleId
{
	UIImage *cached = [self.iconCache objectForKey:bundleId];
	if (cached) return cached;
	UIImage *icon = nil;
	if ([UIImage respondsToSelector:@selector(_applicationIconImageForBundleIdentifier:format:scale:)])
		icon = [UIImage _applicationIconImageForBundleIdentifier:bundleId format:0 scale:[UIScreen mainScreen].scale];
	if (!icon) icon = [UIImage systemImageNamed:@"app.dashed"];
	[self.iconCache setObject:icon forKey:bundleId];
	return icon;
}

#pragma mark - Tablo

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView
{
	return BSSectionCount;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
	return section == BSSectionDownload ? 1 : self.filteredApps.count;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section
{
	return section == BSSectionDownload ? BSL(@"Download") : [NSString stringWithFormat:BSL(@"Installed Apps (%lu)"), (unsigned long)self.filteredApps.count];
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section
{
	if (section != BSSectionDownload) return nil;
	NSString *version = [NSBundle mainBundle].infoDictionary[@"CFBundleShortVersionString"] ?: @"1.0";
	return [NSString stringWithFormat:BSL(@"BaklavaStore v%@\nBased on MuffinStore (Mineek) · GPL-3.0\nApps are downloaded with the Apple ID signed in to the App Store on this device."), version];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
	UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"Cell" forIndexPath:indexPath];
	UIListContentConfiguration *content = [UIListContentConfiguration subtitleCellConfiguration];

	if (indexPath.section == BSSectionDownload) {
		content.text = BSL(@"Download by link or ID");
		content.secondaryText = BSL(@"Enter an App Store link or app ID");
		content.image = [UIImage systemImageNamed:@"arrow.down.circle.fill"];
		content.textProperties.color = [UIColor systemBlueColor];
		cell.accessoryType = UITableViewCellAccessoryNone;
	} else {
		NSDictionary *app = self.filteredApps[indexPath.row];
		content.text = app[@"name"];
		content.secondaryText = app[@"bundleId"];
		content.secondaryTextProperties.color = [UIColor secondaryLabelColor];
		content.image = [self iconForBundleId:app[@"bundleId"]];
		content.imageProperties.maximumSize = CGSizeMake(40, 40);
		content.imageProperties.cornerRadius = 9;
		cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
	}
	content.secondaryTextProperties.color = [UIColor secondaryLabelColor];
	cell.contentConfiguration = content;
	return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
	[tableView deselectRowAtIndexPath:indexPath animated:YES];
	if (indexPath.section == BSSectionDownload) {
		[self promptForLink];
		return;
	}
	NSDictionary *app = self.filteredApps[indexPath.row];
	[self showActionsForApp:app fromView:[tableView cellForRowAtIndexPath:indexPath]];
}

#pragma mark - Uygulama işlemleri

- (void)showActionsForApp:(NSDictionary *)app fromView:(UIView *)view
{
	NSString *bundleId = app[@"bundleId"];
	NSString *version = [BSBackup installedVersionForBundleId:bundleId];
	NSString *message = version ? [NSString stringWithFormat:BSL(@"Installed version: %@"), version] : bundleId;
	NSUInteger backupCount = [[BSBackup allBackups] filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"bundleId == %@", bundleId]].count;

	UIAlertController *sheet = [UIAlertController alertControllerWithTitle:app[@"name"] message:message preferredStyle:UIAlertControllerStyleActionSheet];
	[sheet addAction:[UIAlertAction actionWithTitle:BSL(@"Download an older version") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
		[self lookupAndChooseVersionForApp:app];
	}]];
	[sheet addAction:[UIAlertAction actionWithTitle:BSL(@"Back up data") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
		[self backupApp:app];
	}]];
	[sheet addAction:[UIAlertAction actionWithTitle:BSL(@"Export as IPA") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
		[self chooseIPAExportForApp:app fromView:view];
	}]];
	if (backupCount > 0) {
		NSString *title = [NSString stringWithFormat:BSL(@"Show backups (%lu)"), (unsigned long)backupCount];
		[sheet addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
			BSBackupsViewController *vc = [[BSBackupsViewController alloc] initWithBundleId:bundleId];
			[self.navigationController pushViewController:vc animated:YES];
		}]];
	}
	[sheet addAction:[UIAlertAction actionWithTitle:BSL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
	sheet.popoverPresentationController.sourceView = view ?: self.view;
	sheet.popoverPresentationController.sourceRect = view ? view.bounds : CGRectMake(CGRectGetMidX(self.view.bounds), CGRectGetMidY(self.view.bounds), 1, 1);
	[self presentViewController:sheet animated:YES completion:nil];
}

- (void)lookupAndChooseVersionForApp:(NSDictionary *)app
{
	[self showProgress:BSL(@"Looking up the app on the App Store…")];
	[BSStore lookupAppIdForBundleId:app[@"bundleId"] completion:^(long long appId, NSString *errorMessage) {
		[self hideProgressThen:^{
			if (errorMessage) [self showAlert:BSL(@"Error") message:errorMessage];
			else [self chooseVersionForAppId:appId name:app[@"name"]];
		}];
	}];
}

- (void)backupApp:(NSDictionary *)app
{
	[self showProgress:[NSString stringWithFormat:BSL(@"Backing up %@…"), app[@"name"]]];
	[BSBackup backupBundleId:app[@"bundleId"] completion:^(BSBackupInfo *backup, NSString *errorMessage) {
		[self hideProgressThen:^{
			if (errorMessage) { [self showAlert:BSL(@"Backup failed") message:errorMessage]; return; }
			NSString *size = [NSByteCountFormatter stringFromByteCount:(long long)backup.size countStyle:NSByteCountFormatterCountStyleFile];
			NSString *msg = [NSString stringWithFormat:BSL(@"%@ data backed up (%@%@)."), backup.name, size,
			                 backup.version ? [NSString stringWithFormat:@", v%@", backup.version] : @""];
			UIAlertController *alert = [UIAlertController alertControllerWithTitle:BSL(@"Backup complete") message:msg preferredStyle:UIAlertControllerStyleAlert];
			[alert addAction:[UIAlertAction actionWithTitle:BSL(@"OK") style:UIAlertActionStyleCancel handler:nil]];
			[alert addAction:[UIAlertAction actionWithTitle:BSL(@"Show backups") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
				[self.navigationController pushViewController:[[BSBackupsViewController alloc] initWithBundleId:backup.bundleId] animated:YES];
			}]];
			[self presentViewController:alert animated:YES completion:nil];
		}];
	}];
}

#pragma mark - IPA dışa aktarma

- (void)chooseIPAExportForApp:(NSDictionary *)app fromView:(UIView *)view
{
	NSString *msg = BSL(@"The IPA is saved to the Documents/BaklavaStore/IPAs folder.\n\nApp Store apps are encrypted; the IPA only works on devices signed in with this Apple ID.\n\nIf you choose \"Remove personal info\", your Apple ID email and name are removed from iTunesMetadata.plist.");
	UIAlertController *sheet = [UIAlertController alertControllerWithTitle:BSL(@"Export as IPA") message:msg preferredStyle:UIAlertControllerStyleActionSheet];
	[sheet addAction:[UIAlertAction actionWithTitle:BSL(@"Full IPA (for my own use)") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
		[self exportIPAForApp:app strip:NO];
	}]];
	[sheet addAction:[UIAlertAction actionWithTitle:BSL(@"Remove personal info") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
		[self exportIPAForApp:app strip:YES];
	}]];
	[sheet addAction:[UIAlertAction actionWithTitle:BSL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
	sheet.popoverPresentationController.sourceView = view.window ? view : self.view;
	sheet.popoverPresentationController.sourceRect = view.window ? view.bounds : CGRectMake(CGRectGetMidX(self.view.bounds), CGRectGetMidY(self.view.bounds), 1, 1);
	[self presentViewController:sheet animated:YES completion:nil];
}

- (void)exportIPAForApp:(NSDictionary *)app strip:(BOOL)strip
{
	NSString *name = app[@"name"];
	[self showProgress:[NSString stringWithFormat:BSL(@"Packaging %@…"), name]];
	[BSIPAExport exportBundleId:app[@"bundleId"] stripPersonalInfo:strip progress:^(double fraction) {
		[self showProgress:[NSString stringWithFormat:BSL(@"Packaging %@… %d%%"), name, (int)(fraction * 100)]];
	} completion:^(NSURL *ipaURL, unsigned long long size, BSEncryptionState encryption, NSString *errorMessage) {
		[self hideProgressThen:^{
			if (errorMessage) { [self showAlert:BSL(@"Export failed") message:errorMessage]; return; }
			NSString *sizeText = [NSByteCountFormatter stringFromByteCount:(long long)size countStyle:NSByteCountFormatterCountStyleFile];
			NSString *state = encryption == BSEncryptionFairPlay ? BSL(@"🔒 Encrypted: only works with this Apple ID.")
			                : encryption == BSEncryptionNone ? BSL(@"🔓 Not encrypted.")
			                : BSL(@"Couldn't determine encryption.");
			NSString *msg = [NSString stringWithFormat:BSL(@"%@ (%@)\n%@\n\nLocation: Documents/BaklavaStore/IPAs"), ipaURL.lastPathComponent, sizeText, state];
			UIAlertController *alert = [UIAlertController alertControllerWithTitle:BSL(@"IPA ready") message:msg preferredStyle:UIAlertControllerStyleAlert];
			[alert addAction:[UIAlertAction actionWithTitle:BSL(@"OK") style:UIAlertActionStyleCancel handler:nil]];
			[alert addAction:[UIAlertAction actionWithTitle:BSL(@"Open Library") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
				[self showLibrary];
			}]];
			[alert addAction:[UIAlertAction actionWithTitle:BSL(@"Share") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
				UIActivityViewController *share = [[UIActivityViewController alloc] initWithActivityItems:@[ipaURL] applicationActivities:nil];
				share.popoverPresentationController.sourceView = self.view;
				share.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(self.view.bounds), CGRectGetMidY(self.view.bounds), 1, 1);
				share.popoverPresentationController.permittedArrowDirections = 0;
				[self presentViewController:share animated:YES completion:nil];
			}]];
			[self presentViewController:alert animated:YES completion:nil];
		}];
	}];
}

- (void)showLibrary
{
	[self.navigationController pushViewController:[BSLibraryViewController new] animated:YES];
}

#pragma mark - Dil

- (UIBarButtonItem *)languageButton
{
	NSString *chosen = [BSLocalization preferredLanguage];
	NSMutableArray *actions = [NSMutableArray array];
	UIAction *automatic = [UIAction actionWithTitle:BSL(@"Automatic (device language)") image:nil identifier:nil handler:^(UIAction *a) {
		[BSLocalization setPreferredLanguage:nil];
	}];
	automatic.state = chosen ? UIMenuElementStateOff : UIMenuElementStateOn;
	[actions addObject:automatic];
	for (NSString *lang in [BSLocalization availableLanguages]) {
		UIAction *a = [UIAction actionWithTitle:[BSLocalization displayNameForLanguage:lang] image:nil identifier:nil handler:^(UIAction *action) {
			[BSLocalization setPreferredLanguage:lang];
		}];
		a.state = [chosen isEqualToString:lang] ? UIMenuElementStateOn : UIMenuElementStateOff;
		[actions addObject:a];
	}
	UIMenu *menu = [UIMenu menuWithTitle:BSL(@"Language") children:actions];
	UIBarButtonItem *item = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"globe"] menu:menu];
	item.accessibilityLabel = BSL(@"Language");
	return item;
}

- (void)showBackups
{
	[self.navigationController pushViewController:[[BSBackupsViewController alloc] initWithBundleId:nil] animated:YES];
}

#pragma mark - Akış

- (void)promptForLink
{
	UIAlertController *alert = [UIAlertController alertControllerWithTitle:BSL(@"App") message:BSL(@"Enter the App Store link or app ID") preferredStyle:UIAlertControllerStyleAlert];
	[alert addTextFieldWithConfigurationHandler:^(UITextField *tf) {
		tf.placeholder = @"https://apps.apple.com/app/id123456789";
		tf.clearButtonMode = UITextFieldViewModeWhileEditing;
		tf.autocorrectionType = UITextAutocorrectionTypeNo;
		tf.autocapitalizationType = UITextAutocapitalizationTypeNone;
	}];
	[alert addAction:[UIAlertAction actionWithTitle:BSL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
	[alert addAction:[UIAlertAction actionWithTitle:BSL(@"Continue") style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
		long long appId = [BSStore appIdFromLink:alert.textFields.firstObject.text];
		if (appId <= 0) [self showAlert:BSL(@"Invalid link") message:BSL(@"The link doesn't contain an \"/id123456\" part.")];
		else [self chooseVersionForAppId:appId name:nil];
	}]];
	[self presentViewController:alert animated:YES completion:nil];
}

- (void)chooseVersionForAppId:(long long)appId name:(NSString *)name
{
	NSString *title = name ?: [NSString stringWithFormat:@"ID %lld", appId];
	UIAlertController *sheet = [UIAlertController alertControllerWithTitle:title message:BSL(@"Which version do you want to download?") preferredStyle:UIAlertControllerStyleActionSheet];
	[sheet addAction:[UIAlertAction actionWithTitle:BSL(@"Choose from the version list") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
		[self showVersionListForAppId:appId];
	}]];
	[sheet addAction:[UIAlertAction actionWithTitle:BSL(@"Enter version ID manually") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
		[self promptVersionIdForAppId:appId];
	}]];
	[sheet addAction:[UIAlertAction actionWithTitle:BSL(@"Download the latest version") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
		[self startDownloadAppId:appId versionId:0 label:BSL(@"latest version")];
	}]];
	[sheet addAction:[UIAlertAction actionWithTitle:BSL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];

	// iPad'de action sheet'in bir kaynağa ihtiyacı var.
	sheet.popoverPresentationController.sourceView = self.view;
	sheet.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(self.view.bounds), CGRectGetMidY(self.view.bounds), 1, 1);
	sheet.popoverPresentationController.permittedArrowDirections = 0;
	[self presentViewController:sheet animated:YES completion:nil];
}

- (void)showVersionListForAppId:(long long)appId
{
	[self showProgress:BSL(@"Fetching version list…")];
	[BSStore fetchVersionsForAppId:appId completion:^(NSArray<NSDictionary *> *versions, NSString *errorMessage) {
		[self hideProgressThen:^{
			if (errorMessage) { [self showAlert:BSL(@"Couldn't get the list") message:errorMessage]; return; }
			BSVersionPickerViewController *picker = [[BSVersionPickerViewController alloc] initWithVersions:versions completion:^(NSDictionary *v) {
				long long versionId = [[NSString stringWithFormat:@"%@", v[@"external_identifier"]] longLongValue];
				[self startDownloadAppId:appId versionId:versionId label:[NSString stringWithFormat:@"%@", v[@"bundle_version"] ?: BSL(@"selected version")]];
			}];
			UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:picker];
			UISheetPresentationController *sheet = nav.sheetPresentationController;
			if (sheet) {
				sheet.detents = @[[UISheetPresentationControllerDetent mediumDetent], [UISheetPresentationControllerDetent largeDetent]];
				sheet.prefersGrabberVisible = YES;
			}
			[self presentViewController:nav animated:YES completion:nil];
		}];
	}];
}

- (void)promptVersionIdForAppId:(long long)appId
{
	UIAlertController *alert = [UIAlertController alertControllerWithTitle:BSL(@"Version ID") message:BSL(@"Enter the ID (external identifier) of the version you want to download") preferredStyle:UIAlertControllerStyleAlert];
	[alert addTextFieldWithConfigurationHandler:^(UITextField *tf) {
		tf.placeholder = BSL(@"e.g. 862512345");
		tf.keyboardType = UIKeyboardTypeNumberPad;
	}];
	[alert addAction:[UIAlertAction actionWithTitle:BSL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
	[alert addAction:[UIAlertAction actionWithTitle:BSL(@"Download") style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
		long long versionId = [alert.textFields.firstObject.text longLongValue];
		if (versionId <= 0) [self showAlert:BSL(@"Invalid ID") message:BSL(@"The version ID must contain only digits.")];
		else [self startDownloadAppId:appId versionId:versionId label:[NSString stringWithFormat:@"ID %lld", versionId]];
	}]];
	[self presentViewController:alert animated:YES completion:nil];
}

- (void)startDownloadAppId:(long long)appId versionId:(long long)versionId label:(NSString *)label
{
	[self showProgress:[NSString stringWithFormat:BSL(@"Sending request (%@)…"), label]];
	[BSStore downloadAppId:appId versionId:versionId completion:^(NSString *errorMessage) {
		[self hideProgressThen:^{
			if (errorMessage) [self showAlert:BSL(@"Download failed") message:errorMessage];
			else [self showAlert:BSL(@"Request sent") message:BSL(@"The download will start in the background; you can follow it on the home screen. If the app is already installed, you may need to delete it first.")];
		}];
	}];
}

#pragma mark - Uyarılar

- (void)showAlert:(NSString *)title message:(NSString *)message
{
	UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
	[alert addAction:[UIAlertAction actionWithTitle:BSL(@"OK") style:UIAlertActionStyleDefault handler:nil]];
	UIViewController *top = self.presentedViewController ?: self;
	[top presentViewController:alert animated:YES completion:nil];
}

- (void)showProgress:(NSString *)message
{
	if (self.progressAlert) { self.progressAlert.message = [message stringByAppendingString:@"\n\n"]; return; }
	self.progressAlert = [UIAlertController alertControllerWithTitle:BSL(@"Please wait") message:[message stringByAppendingString:@"\n\n"] preferredStyle:UIAlertControllerStyleAlert];
	UIActivityIndicatorView *spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
	spinner.translatesAutoresizingMaskIntoConstraints = NO;
	[spinner startAnimating];
	[self.progressAlert.view addSubview:spinner];
	[NSLayoutConstraint activateConstraints:@[
		[spinner.centerXAnchor constraintEqualToAnchor:self.progressAlert.view.centerXAnchor],
		[spinner.bottomAnchor constraintEqualToAnchor:self.progressAlert.view.bottomAnchor constant:-16]
	]];
	[self presentViewController:self.progressAlert animated:YES completion:nil];
}

- (void)hideProgressThen:(void (^)(void))next
{
	UIAlertController *alert = self.progressAlert;
	self.progressAlert = nil;
	if (alert && self.presentedViewController == alert) [self dismissViewControllerAnimated:YES completion:next];
	else if (next) next();
}

@end
