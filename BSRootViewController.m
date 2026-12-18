#import "BSRootViewController.h"
#import "BSLocalization.h"
#import "BSVersionPickerViewController.h"
#import "BSStore.h"
#import "BSBackup.h"
#import "BSBackupsViewController.h"
#import "BSIPAExport.h"
#import "BSLibraryViewController.h"
#import "BSPrivate.h"
#import "BSFavorites.h"
#import "BSFavoriteVersionsViewController.h"
#import "BSIconLoader.h"
#import "BSPurchasesViewController.h"
#import "BSIPADownloader.h"

typedef NS_ENUM(NSInteger, BSSection) {
	BSSectionDownload = 0,
	BSSectionFavorites,
	BSSectionAppStore,
	BSSectionInstalled
};

// App Store araması için en az bu kadar harf gerekir.
static const NSUInteger kBSMinSearchLength = 2;

@interface BSRootViewController () <UISearchResultsUpdating, UISearchBarDelegate>
@property (nonatomic, copy) NSArray<NSDictionary *> *apps;      // @{name, bundleId}
@property (nonatomic, copy) NSArray<NSDictionary *> *filteredApps;
@property (nonatomic, copy) NSSet<NSString *> *installedIds;
@property (nonatomic, copy) NSArray<NSDictionary *> *filteredFavorites;
@property (nonatomic, assign) NSUInteger favoriteVersionCount;
@property (nonatomic, copy) NSArray<NSNumber *> *sections;
@property (nonatomic, strong) UISearchController *searchController;
@property (nonatomic, strong) UIAlertController *progressAlert;

// App Store araması
@property (nonatomic, copy) NSString *storeQuery;               // sonuçları gösterilen arama
@property (nonatomic, copy) NSArray<NSDictionary *> *storeResults;
@property (nonatomic, copy) NSString *storeError;
@property (nonatomic, assign) BOOL storeSearching;
@property (nonatomic, strong) NSURLSessionDataTask *storeTask;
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
	self.searchController.searchBar.placeholder = BSL(@"Search apps and the App Store");
	self.searchController.searchBar.delegate = self;
	self.navigationItem.searchController = self.searchController;
	self.definesPresentationContext = YES;

	self.refreshControl = [UIRefreshControl new];
	[self.refreshControl addTarget:self action:@selector(reloadApps) forControlEvents:UIControlEventValueChanged];

	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(reloadApps) name:UIApplicationWillEnterForegroundNotification object:nil];
	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(favoritesChanged) name:BSFavoritesDidChangeNotification object:nil];
	[self reloadApps];
}

- (void)dealloc
{
	[[NSNotificationCenter defaultCenter] removeObserver:self];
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
	self.installedIds = [NSSet setWithArray:[list valueForKey:@"bundleId"]];
	[self applyFilter];
	[self.refreshControl endRefreshing];
}

- (void)favoritesChanged
{
	[self applyFilter];
}

- (NSString *)currentQuery
{
	return [self.searchController.searchBar.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] ?: @"";
}

// Kurulu uygulamaları ve favorileri arama metnine göre süzer, bölümleri yeniden kurar.
- (void)applyFilter
{
	NSString *query = [self currentQuery];
	NSArray *favorites = [BSFavorites favoriteApps];
	if (query.length == 0) {
		self.filteredApps = self.apps;
		self.filteredFavorites = favorites;
	} else {
		NSPredicate *p = [NSPredicate predicateWithFormat:@"name CONTAINS[cd] %@ OR bundleId CONTAINS[cd] %@", query, query];
		self.filteredApps = [self.apps filteredArrayUsingPredicate:p];
		self.filteredFavorites = [favorites filteredArrayUsingPredicate:p];
	}
	self.favoriteVersionCount = query.length == 0 ? [BSFavorites favoriteVersions].count : 0;

	NSMutableArray *sections = [NSMutableArray array];
	if (query.length == 0) [sections addObject:@(BSSectionDownload)];
	if (self.filteredFavorites.count || self.favoriteVersionCount) [sections addObject:@(BSSectionFavorites)];
	if (query.length >= kBSMinSearchLength) [sections addObject:@(BSSectionAppStore)];
	[sections addObject:@(BSSectionInstalled)];
	self.sections = sections;
	[self.tableView reloadData];
}

- (void)updateSearchResultsForSearchController:(UISearchController *)searchController
{
	[self applyFilter];

	// App Store araması: yazmayı bırakınca (0,4 sn) başlar.
	[NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(runStoreSearch) object:nil];
	NSString *query = [self currentQuery];
	if (query.length < kBSMinSearchLength) {
		[self.storeTask cancel];
		self.storeTask = nil;
		self.storeQuery = nil;
		self.storeResults = nil;
		self.storeError = nil;
		self.storeSearching = NO;
		return;
	}
	if (![query isEqualToString:self.storeQuery]) {
		self.storeSearching = YES;
		[self reloadStoreSection];
		[self performSelector:@selector(runStoreSearch) withObject:nil afterDelay:0.4];
	}
}

- (void)searchBarSearchButtonClicked:(UISearchBar *)searchBar
{
	// "Ara" tuşu: beklemeden ara.
	[NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(runStoreSearch) object:nil];
	if ([self currentQuery].length >= kBSMinSearchLength) [self runStoreSearch];
	[searchBar resignFirstResponder];
}

- (void)runStoreSearch
{
	NSString *query = [self currentQuery];
	if (query.length < kBSMinSearchLength) return;
	[self.storeTask cancel];
	self.storeSearching = YES;
	self.storeError = nil;
	[self reloadStoreSection];

	__weak typeof(self) weakSelf = self;
	self.storeTask = [BSStore searchAppStore:query completion:^(NSArray<NSDictionary *> *results, NSString *errorMessage) {
		BSRootViewController *me = weakSelf;
		if (!me || ![[me currentQuery] isEqualToString:query]) return;   // bu arada metin değişti
		me.storeTask = nil;
		me.storeSearching = NO;
		me.storeQuery = query;
		me.storeResults = results ?: @[];
		me.storeError = errorMessage;
		[me reloadStoreSection];
	}];
}

- (void)reloadStoreSection
{
	[self.tableView reloadData];
}

#pragma mark - Simgeler

- (UIImage *)iconForBundleId:(NSString *)bundleId artworkURL:(NSString *)artworkURL indexPath:(NSIndexPath *)indexPath
{
	UIImage *icon = [self.installedIds containsObject:bundleId] ? BSInstalledAppIcon(bundleId) : nil;
	if (icon) return icon;
	icon = BSCachedRemoteIcon(artworkURL);
	if (icon) return icon;
	if (artworkURL.length) {
		BSLoadRemoteIcon(artworkURL, ^(UIImage *image) {
			if (!image) return;
			// Hücre hâlâ aynı yerdeyse yenile.
			if ([self.tableView.indexPathsForVisibleRows containsObject:indexPath])
				[self.tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationNone];
		});
		return BSPlaceholderIcon();
	}
	return [UIImage systemImageNamed:@"app.dashed"];
}

#pragma mark - Tablo

- (BSSection)sectionKind:(NSInteger)section
{
	return (BSSection)[self.sections[section] integerValue];
}

// App Store bölümünde sonuç yokken gösterilen bilgi satırı
- (BOOL)storeShowsStatusRow
{
	return self.storeSearching || self.storeError || self.storeResults.count == 0;
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView
{
	return self.sections.count;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
	switch ([self sectionKind:section]) {
		case BSSectionDownload:  return 2;   // link/ID ile indir, satın alınanlar
		case BSSectionFavorites: return self.filteredFavorites.count + (self.favoriteVersionCount ? 1 : 0);
		case BSSectionAppStore:  return [self storeShowsStatusRow] ? 1 : self.storeResults.count;
		case BSSectionInstalled: return self.filteredApps.count;
	}
	return 0;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section
{
	switch ([self sectionKind:section]) {
		case BSSectionDownload:  return BSL(@"Download");
		case BSSectionFavorites: return BSL(@"Favorites");
		case BSSectionAppStore:  return BSLF(@"App Store (%@)", [BSStore storeCountry].uppercaseString);
		case BSSectionInstalled: return [NSString stringWithFormat:BSL(@"Installed Apps (%lu)"), (unsigned long)self.filteredApps.count];
	}
	return nil;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section
{
	BSSection kind = [self sectionKind:section];
	if (kind == BSSectionAppStore && !self.storeSearching && self.storeResults.count)
		return BSL(@"Paid apps can only be downloaded if this Apple ID has bought them.");
	if (kind != BSSectionDownload) return nil;
	NSString *version = [NSBundle mainBundle].infoDictionary[@"CFBundleShortVersionString"] ?: @"1.0";
	return [NSString stringWithFormat:BSL(@"BaklavaStore v%@\nBased on MuffinStore (Mineek) · GPL-3.0\nApps are downloaded with the Apple ID signed in to the App Store on this device."), version];
}

- (void)configureAppContent:(UIListContentConfiguration *)content
{
	content.imageProperties.maximumSize = CGSizeMake(40, 40);
	content.imageProperties.reservedLayoutSize = CGSizeMake(40, 40);
	content.imageProperties.cornerRadius = 9;
	content.secondaryTextProperties.color = [UIColor secondaryLabelColor];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
	UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"Cell" forIndexPath:indexPath];
	UIListContentConfiguration *content = [UIListContentConfiguration subtitleCellConfiguration];
	content.secondaryTextProperties.color = [UIColor secondaryLabelColor];
	cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
	cell.selectionStyle = UITableViewCellSelectionStyleDefault;
	cell.accessoryView = nil;

	switch ([self sectionKind:indexPath.section]) {
		case BSSectionDownload: {
			if (indexPath.row == 1) {
				content.text = BSL(@"Purchased Apps");
				content.secondaryText = BSL(@"Apps this Apple ID has downloaded before");
				content.image = [UIImage systemImageNamed:@"bag.fill"];
				break;
			}
			content.text = BSL(@"Download by link or ID");
			content.secondaryText = BSL(@"Enter an App Store link or app ID");
			content.image = [UIImage systemImageNamed:@"arrow.down.circle.fill"];
			content.textProperties.color = [UIColor systemBlueColor];
			cell.accessoryType = UITableViewCellAccessoryNone;
			break;
		}
		case BSSectionFavorites: {
			if (indexPath.row >= (NSInteger)self.filteredFavorites.count) {
				content.text = BSL(@"Favorite Versions");
				content.secondaryText = BSLF(@"%lu versions", (unsigned long)self.favoriteVersionCount);
				content.image = [UIImage systemImageNamed:@"star.square.on.square.fill"];
				content.imageProperties.tintColor = [UIColor systemYellowColor];
				break;
			}
			NSDictionary *app = self.filteredFavorites[indexPath.row];
			BOOL installed = [self.installedIds containsObject:app[@"bundleId"]];
			content.text = app[@"name"] ?: app[@"bundleId"];
			content.secondaryText = installed ? app[@"bundleId"] : BSLF(@"Not installed · %@", app[@"bundleId"]);
			content.image = [self iconForBundleId:app[@"bundleId"] artworkURL:app[@"artworkURL"] indexPath:indexPath];
			[self configureAppContent:content];
			break;
		}
		case BSSectionAppStore: {
			if ([self storeShowsStatusRow]) {
				cell.accessoryType = UITableViewCellAccessoryNone;
				cell.selectionStyle = self.storeError ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleNone;
				content.textProperties.color = [UIColor secondaryLabelColor];
				if (self.storeSearching) {
					content.text = BSL(@"Searching the App Store…");
					UIActivityIndicatorView *spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
					[spinner startAnimating];
					cell.accessoryView = spinner;
				} else if (self.storeError) {
					content.text = BSL(@"Search failed. Tap to try again.");
					content.secondaryText = self.storeError;
				} else {
					content.text = BSL(@"No results on the App Store.");
				}
				break;
			}
			NSDictionary *app = self.storeResults[indexPath.row];
			content.text = app[@"name"];
			NSMutableArray *details = [NSMutableArray array];
			if ([self.installedIds containsObject:app[@"bundleId"]]) [details addObject:BSL(@"Installed")];
			if (app[@"seller"]) [details addObject:app[@"seller"]];
			if (app[@"version"]) [details addObject:[@"v" stringByAppendingString:app[@"version"]]];
			if ([app[@"paid"] boolValue]) [details addObject:app[@"price"] ?: BSL(@"Paid")];
			content.secondaryText = [details componentsJoinedByString:@" · "];
			content.secondaryTextProperties.numberOfLines = 1;
			content.image = [self iconForBundleId:app[@"bundleId"] artworkURL:app[@"artworkURL"] indexPath:indexPath];
			[self configureAppContent:content];
			break;
		}
		case BSSectionInstalled: {
			NSDictionary *app = self.filteredApps[indexPath.row];
			content.text = app[@"name"];
			content.secondaryText = app[@"bundleId"];
			content.image = [self iconForBundleId:app[@"bundleId"] artworkURL:nil indexPath:indexPath];
			[self configureAppContent:content];
			break;
		}
	}
	cell.contentConfiguration = content;
	return cell;
}

// Satırdaki uygulama (favori, App Store sonucu ya da kurulu uygulama); yoksa nil
- (NSDictionary *)appAtIndexPath:(NSIndexPath *)indexPath
{
	switch ([self sectionKind:indexPath.section]) {
		case BSSectionFavorites:
			return indexPath.row < (NSInteger)self.filteredFavorites.count ? self.filteredFavorites[indexPath.row] : nil;
		case BSSectionAppStore:
			return [self storeShowsStatusRow] ? nil : self.storeResults[indexPath.row];
		case BSSectionInstalled:
			return self.filteredApps[indexPath.row];
		default:
			return nil;
	}
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
	[tableView deselectRowAtIndexPath:indexPath animated:YES];
	UIView *cellView = [tableView cellForRowAtIndexPath:indexPath];
	BSSection kind = [self sectionKind:indexPath.section];

	if (kind == BSSectionDownload) {
		if (indexPath.row == 1) [self showPurchases];
		else [self promptForLink];
		return;
	}
	if (kind == BSSectionFavorites && indexPath.row >= (NSInteger)self.filteredFavorites.count) {
		[self.navigationController pushViewController:[BSFavoriteVersionsViewController new] animated:YES];
		return;
	}
	if (kind == BSSectionAppStore && [self storeShowsStatusRow]) {
		if (self.storeError) [self runStoreSearch];
		return;
	}

	NSDictionary *app = [self appAtIndexPath:indexPath];
	if (!app) return;
	if (kind == BSSectionAppStore) {
		[self showStoreActionsForApp:app fromView:cellView];
	} else if ([self.installedIds containsObject:app[@"bundleId"]]) {
		[self showActionsForApp:app fromView:cellView];
	} else {
		// Kurulu olmayan favori
		[self showStoreActionsForApp:app fromView:cellView];
	}
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView leadingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath
{
	NSDictionary *app = [self appAtIndexPath:indexPath];
	if (!app) return nil;
	BOOL favorite = [BSFavorites isFavoriteApp:app[@"bundleId"]];
	UIContextualAction *action = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal
	                                                                     title:favorite ? BSL(@"Unfavorite") : BSL(@"Favorite")
	                                                                   handler:^(UIContextualAction *a, UIView *view, void (^done)(BOOL)) {
		done(YES);
		// Tablo kaydırma animasyonu bitince güncellensin.
		dispatch_async(dispatch_get_main_queue(), ^{ [self toggleFavoriteApp:app]; });
	}];
	action.image = [UIImage systemImageNamed:favorite ? @"star.slash" : @"star.fill"];
	action.backgroundColor = favorite ? [UIColor systemGrayColor] : [UIColor systemYellowColor];
	UISwipeActionsConfiguration *config = [UISwipeActionsConfiguration configurationWithActions:@[action]];
	config.performsFirstActionWithFullSwipe = YES;
	return config;
}

#pragma mark - Favoriler

- (void)toggleFavoriteApp:(NSDictionary *)app
{
	NSString *bundleId = app[@"bundleId"];
	if (bundleId.length == 0) return;
	if ([BSFavorites isFavoriteApp:bundleId]) {
		[BSFavorites removeFavoriteApp:bundleId];
	} else {
		[BSFavorites addFavoriteApp:app];
		// Kurulu uygulamanın App Store bilgisi (ID, simge) sonradan doldurulur;
		// böylece uygulama silinse bile favorilerden indirilebilir.
		if (!app[@"appId"]) {
			[BSStore lookupAppForBundleId:bundleId completion:^(NSDictionary *info, NSString *errorMessage) {
				if (info) [BSFavorites updateFavoriteApp:bundleId withInfo:info];
			}];
		}
	}
	UIImpactFeedbackGenerator *haptic = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
	[haptic impactOccurred];
}

- (UIAlertAction *)favoriteActionForApp:(NSDictionary *)app
{
	BOOL favorite = [BSFavorites isFavoriteApp:app[@"bundleId"]];
	return [UIAlertAction actionWithTitle:favorite ? BSL(@"Remove from Favorites") : BSL(@"Add to Favorites")
	                                style:UIAlertActionStyleDefault
	                              handler:^(UIAlertAction *a) { [self toggleFavoriteApp:app]; }];
}

// App Store sonucu ya da kurulu olmayan favori için menü
- (void)showStoreActionsForApp:(NSDictionary *)app fromView:(UIView *)view
{
	long long appId = [app[@"appId"] respondsToSelector:@selector(longLongValue)] ? [app[@"appId"] longLongValue] : 0;
	if (appId <= 0) {
		// Favoride ID yoksa önce App Store'da bul.
		[self showProgress:BSL(@"Looking up the app on the App Store…")];
		[BSStore lookupAppForBundleId:app[@"bundleId"] completion:^(NSDictionary *info, NSString *errorMessage) {
			[self hideProgressThen:^{
				if (!info) { [self showAlert:BSL(@"Error") message:errorMessage]; return; }
				if ([BSFavorites isFavoriteApp:app[@"bundleId"]]) [BSFavorites updateFavoriteApp:app[@"bundleId"] withInfo:info];
				NSMutableDictionary *merged = [app mutableCopy];
				[merged addEntriesFromDictionary:info];
				[self showStoreActionsForApp:merged fromView:view];
			}];
		}];
		return;
	}
	[self chooseVersionForApp:app fromView:view];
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
		[self lookupAndChooseVersionForApp:app fromView:view];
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
	[sheet addAction:[self favoriteActionForApp:app]];
	[sheet addAction:[UIAlertAction actionWithTitle:BSL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
	sheet.popoverPresentationController.sourceView = view ?: self.view;
	sheet.popoverPresentationController.sourceRect = view ? view.bounds : CGRectMake(CGRectGetMidX(self.view.bounds), CGRectGetMidY(self.view.bounds), 1, 1);
	[[self topPresenter] presentViewController:sheet animated:YES completion:nil];
}

- (void)lookupAndChooseVersionForApp:(NSDictionary *)app fromView:(UIView *)view
{
	[self showProgress:BSL(@"Looking up the app on the App Store…")];
	[BSStore lookupAppForBundleId:app[@"bundleId"] completion:^(NSDictionary *info, NSString *errorMessage) {
		[self hideProgressThen:^{
			if (!info) {
				// Sunucuya ulaşılamadıysa ID'yi cihazdaki iTunesMetadata.plist'ten al ve devam et.
				long long localId = [BSStore installedAppIdForBundleId:app[@"bundleId"]];
				if (localId <= 0) { [self showAlert:BSL(@"Error") message:errorMessage]; return; }
				NSMutableDictionary *local = [app mutableCopy];
				local[@"appId"] = @(localId);
				[self chooseVersionForApp:local fromView:view];
				return;
			}
			if ([BSFavorites isFavoriteApp:app[@"bundleId"]]) [BSFavorites updateFavoriteApp:app[@"bundleId"] withInfo:info];
			NSMutableDictionary *merged = [info mutableCopy];
			merged[@"name"] = app[@"name"] ?: info[@"name"];   // cihazdaki ad
			[self chooseVersionForApp:merged fromView:view];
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
			[[self topPresenter] presentViewController:alert animated:YES completion:nil];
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
	[[self topPresenter] presentViewController:sheet animated:YES completion:nil];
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
				[[self topPresenter] presentViewController:share animated:YES completion:nil];
			}]];
			[[self topPresenter] presentViewController:alert animated:YES completion:nil];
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

- (void)showPurchases
{
	BSPurchasesViewController *vc = [BSPurchasesViewController new];
	__weak typeof(self) weakSelf = self;
	vc.onSelect = ^(NSDictionary *app, UIView *sourceView) {
		BSRootViewController *me = weakSelf;
		if (!me) return;
		// Kurulu uygulamada yedekleme gibi tüm işlemler, kurulu değilse sürüm seçme menüsü
		if ([me.installedIds containsObject:app[@"bundleId"]]) [me showActionsForApp:app fromView:sourceView];
		else [me showStoreActionsForApp:app fromView:sourceView];
	};
	[self.navigationController pushViewController:vc animated:YES];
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
		else [self lookupAndChooseVersionForAppId:appId];
	}]];
	[[self topPresenter] presentViewController:alert animated:YES completion:nil];
}

#pragma mark - Seçilen sürüm: kur ya da IPA olarak indir

- (void)chooseActionForApp:(NSDictionary *)app versionId:(long long)versionId version:(NSString *)version
{
	long long appId = [app[@"appId"] longLongValue];
	NSString *label = version ?: BSL(@"selected version");
	NSString *title = app[@"name"] ? [NSString stringWithFormat:@"%@ %@", app[@"name"], label] : label;
	UIAlertController *sheet = [UIAlertController alertControllerWithTitle:title message:[NSString stringWithFormat:@"ID: %lld", versionId] preferredStyle:UIAlertControllerStyleActionSheet];
	[sheet addAction:[UIAlertAction actionWithTitle:BSL(@"Install (via the App Store)") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
		[self startDownloadAppId:appId versionId:versionId label:label];
	}]];
	[sheet addAction:[UIAlertAction actionWithTitle:BSL(@"Download as IPA") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
		[self downloadIPAForApp:app versionId:versionId version:version];
	}]];
	[sheet addAction:[UIAlertAction actionWithTitle:BSL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
	sheet.popoverPresentationController.sourceView = self.view;
	sheet.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(self.view.bounds), CGRectGetMidY(self.view.bounds), 1, 1);
	sheet.popoverPresentationController.permittedArrowDirections = 0;
	[[self topPresenter] presentViewController:sheet animated:YES completion:nil];
}

- (void)downloadIPAForApp:(NSDictionary *)app versionId:(long long)versionId version:(NSString *)version
{
	UIAlertController *alert = [UIAlertController alertControllerWithTitle:BSL(@"Download as IPA") message:BSL(@"Asking iTunes for the download…") preferredStyle:UIAlertControllerStyleAlert];
	[alert addAction:[UIAlertAction actionWithTitle:BSL(@"Cancel") style:UIAlertActionStyleCancel handler:^(UIAlertAction *a) {
		[BSIPADownloader cancel];
	}]];
	[[self topPresenter] presentViewController:alert animated:YES completion:nil];

	__block NSString *currentStatus = BSL(@"Asking iTunes for the download…");
	__weak UIAlertController *weakAlert = alert;
	[BSIPADownloader downloadAppId:[app[@"appId"] longLongValue] versionId:versionId name:app[@"name"] version:version status:^(NSString *status) {
		currentStatus = status;
		weakAlert.message = status;
	} progress:^(long long done, long long total) {
		NSString *doneText = [NSByteCountFormatter stringFromByteCount:done countStyle:NSByteCountFormatterCountStyleFile];
		if (total > 0) {
			NSString *totalText = [NSByteCountFormatter stringFromByteCount:total countStyle:NSByteCountFormatterCountStyleFile];
			weakAlert.message = [NSString stringWithFormat:@"%@\n%d%% · %@ / %@", currentStatus, (int)(done * 100 / total), doneText, totalText];
		} else {
			weakAlert.message = [NSString stringWithFormat:@"%@\n%@", currentStatus, doneText];
		}
	} completion:^(NSString *ipaPath, NSString *errorMessage) {
		void (^show)(void) = ^{
			if (!ipaPath) {
				if (![errorMessage isEqualToString:BSL(@"The download was cancelled.")]) [self showAlert:BSL(@"Couldn't download the IPA") message:errorMessage];
				return;
			}
			NSString *message = BSLF(@"%@ was saved to the IPA Library.\n\nThe IPA is encrypted: it only works on devices signed in with this Apple ID.", ipaPath.lastPathComponent);
			UIAlertController *done = [UIAlertController alertControllerWithTitle:BSL(@"IPA downloaded") message:message preferredStyle:UIAlertControllerStyleAlert];
			[done addAction:[UIAlertAction actionWithTitle:BSL(@"OK") style:UIAlertActionStyleCancel handler:nil]];
			[done addAction:[UIAlertAction actionWithTitle:BSL(@"Open Library") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
				[self showLibrary];
			}]];
			[[self topPresenter] presentViewController:done animated:YES completion:nil];
		};
		UIAlertController *progress = weakAlert;
		if (progress.presentingViewController && !progress.isBeingDismissed) [progress.presentingViewController dismissViewControllerAnimated:YES completion:show];
		else show();
	}];
}

// Linkle girilen uygulamanın adını ve simgesini bul; bulunamazsa sadece ID ile devam et.
- (void)lookupAndChooseVersionForAppId:(long long)appId
{
	[self showProgress:BSL(@"Looking up the app on the App Store…")];
	[BSStore lookupAppForAppId:appId completion:^(NSDictionary *info, NSString *errorMessage) {
		[self hideProgressThen:^{
			[self chooseVersionForApp:info ?: @{@"appId": @(appId)} fromView:nil];
		}];
	}];
}

// app: appId (zorunlu), name, bundleId, artworkURL, paid, price
- (void)chooseVersionForApp:(NSDictionary *)app fromView:(UIView *)view
{
	long long appId = [app[@"appId"] longLongValue];
	NSString *title = app[@"name"] ?: [NSString stringWithFormat:@"ID %lld", appId];
	NSString *message = BSL(@"Which version do you want to download?");
	if ([app[@"paid"] boolValue])
		message = [message stringByAppendingFormat:@"\n\n%@", BSLF(@"Paid app (%@): it can only be downloaded if this Apple ID has bought it.", app[@"price"] ?: BSL(@"Paid"))];

	UIAlertController *sheet = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleActionSheet];
	[sheet addAction:[UIAlertAction actionWithTitle:BSL(@"Choose from the version list") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
		[self showVersionListForApp:app];
	}]];
	[sheet addAction:[UIAlertAction actionWithTitle:BSL(@"Enter version ID manually") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
		[self promptVersionIdForAppId:appId];
	}]];
	[sheet addAction:[UIAlertAction actionWithTitle:BSL(@"Download the latest version") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
		[self startDownloadAppId:appId versionId:0 label:BSL(@"latest version")];
	}]];
	if ([app[@"bundleId"] length] > 0) [sheet addAction:[self favoriteActionForApp:app]];
	[sheet addAction:[UIAlertAction actionWithTitle:BSL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];

	// iPad'de action sheet'in bir kaynağa ihtiyacı var.
	if (view.window) {
		sheet.popoverPresentationController.sourceView = view;
		sheet.popoverPresentationController.sourceRect = view.bounds;
	} else {
		sheet.popoverPresentationController.sourceView = self.view;
		sheet.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(self.view.bounds), CGRectGetMidY(self.view.bounds), 1, 1);
		sheet.popoverPresentationController.permittedArrowDirections = 0;
	}
	[[self topPresenter] presentViewController:sheet animated:YES completion:nil];
}

- (void)showVersionListForApp:(NSDictionary *)app
{
	long long appId = [app[@"appId"] longLongValue];
	[self showProgress:BSL(@"Fetching version list…")];
	[BSStore fetchVersionsForAppId:appId bundleId:app[@"bundleId"] completion:^(NSArray<NSDictionary *> *versions, NSString *sourceNote, NSString *errorMessage) {
		[self hideProgressThen:^{
			if (errorMessage) {
				NSString *message = sourceNote.length ? [NSString stringWithFormat:@"%@\n\n%@", errorMessage, sourceNote] : errorMessage;
				[self showAlert:BSL(@"Couldn't get the list") message:message];
				return;
			}
			BSVersionPickerViewController *picker = [[BSVersionPickerViewController alloc] initWithVersions:versions appInfo:app completion:^(NSDictionary *v) {
				long long versionId = [[NSString stringWithFormat:@"%@", v[@"external_identifier"]] longLongValue];
				NSString *version = v[@"bundle_version"] ? [NSString stringWithFormat:@"%@", v[@"bundle_version"]] : nil;
				[self chooseActionForApp:app versionId:versionId version:version];
			}];
			picker.sourceNote = sourceNote;
			UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:picker];
			UISheetPresentationController *sheet = nav.sheetPresentationController;
			if (sheet) {
				sheet.detents = @[[UISheetPresentationControllerDetent mediumDetent], [UISheetPresentationControllerDetent largeDetent]];
				sheet.prefersGrabberVisible = YES;
			}
			[[self topPresenter] presentViewController:nav animated:YES completion:nil];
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
	[[self topPresenter] presentViewController:alert animated:YES completion:nil];
}

- (void)startDownloadAppId:(long long)appId versionId:(long long)versionId label:(NSString *)label
{
	[self showProgress:[NSString stringWithFormat:BSL(@"Sending request (%@)…"), label]];
	[BSStore downloadAppId:appId versionId:versionId completion:^(NSString *errorMessage) {
		[self hideProgressThen:^{
			if (errorMessage) [self showAlert:BSL(@"Download failed") message:errorMessage];
			else [self showAlert:BSL(@"Request sent") message:BSL(@"The App Store accepted the request. The download will start in the background; you can follow it on the home screen.\n\nIf the app is already installed, you may need to delete it first. If nothing appears, the details are in Documents/BaklavaStore/itunes-log.txt.")];
		}];
	}];
}

#pragma mark - Uyarılar

- (void)showAlert:(NSString *)title message:(NSString *)message
{
	UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
	[alert addAction:[UIAlertAction actionWithTitle:BSL(@"OK") style:UIAlertActionStyleDefault handler:nil]];
	[[self topPresenter] presentViewController:alert animated:YES completion:nil];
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
	[[self topPresenter] presentViewController:self.progressAlert animated:YES completion:nil];
}

- (void)hideProgressThen:(void (^)(void))next
{
	UIAlertController *alert = self.progressAlert;
	self.progressAlert = nil;
	UIViewController *presenter = alert.presentingViewController;
	if (alert && presenter && !alert.isBeingDismissed) [presenter dismissViewControllerAnimated:YES completion:next];
	else if (next) next();
}

// Arama açıkken ekranı arama denetleyicisi sunuyor; yeni pencereler en üstteki denetleyiciden açılmalı.
- (UIViewController *)topPresenter
{
	// Başka bir ekran (ör. Satın Alınanlar) üstteyse pencereler onun üzerinden açılır.
	UIViewController *vc = self;
	if (!self.view.window && self.navigationController.topViewController) vc = self.navigationController.topViewController;
	while (vc.presentedViewController && !vc.presentedViewController.isBeingDismissed)
		vc = vc.presentedViewController;
	return vc;
}

@end
