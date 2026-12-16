#import "BSPurchasesViewController.h"
#import "BSPurchases.h"
#import "BSStore.h"
#import "BSFavorites.h"
#import "BSIconLoader.h"
#import "BSLocalization.h"
#import "BSPrivate.h"

@interface BSPurchasesViewController () <UISearchResultsUpdating>
@property (nonatomic, copy) NSArray<NSDictionary *> *apps;        // tüm liste
@property (nonatomic, copy) NSArray<NSDictionary *> *visibleApps; // süzülmüş
@property (nonatomic, copy) NSString *errorMessage;
@property (nonatomic, assign) BOOL loading;
@property (nonatomic, assign) BOOL onlyNotInstalled;
@property (nonatomic, strong) UISearchController *searchController;
@property (nonatomic, strong) NSDateFormatter *dateFormatter;
@end

@implementation BSPurchasesViewController

- (instancetype)init
{
	return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)viewDidLoad
{
	[super viewDidLoad];
	self.title = BSL(@"Purchased Apps");
	[self.tableView registerClass:[UITableViewCell class] forCellReuseIdentifier:@"Cell"];

	self.dateFormatter = [NSDateFormatter new];
	self.dateFormatter.locale = [NSLocale localeWithLocaleIdentifier:[BSLocalization currentLanguage]];
	self.dateFormatter.dateStyle = NSDateFormatterMediumStyle;
	self.dateFormatter.timeStyle = NSDateFormatterNoStyle;

	self.searchController = [[UISearchController alloc] initWithSearchResultsController:nil];
	self.searchController.searchResultsUpdater = self;
	self.searchController.obscuresBackgroundDuringPresentation = NO;
	self.searchController.searchBar.placeholder = BSL(@"Search purchased apps");
	self.navigationItem.searchController = self.searchController;
	self.navigationItem.hidesSearchBarWhenScrolling = NO;
	self.definesPresentationContext = YES;

	self.refreshControl = [UIRefreshControl new];
	[self.refreshControl addTarget:self action:@selector(reload) forControlEvents:UIControlEventValueChanged];
	[self updateFilterButton];

	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(refreshInstalledState) name:UIApplicationWillEnterForegroundNotification object:nil];
	[self reload];
}

- (void)dealloc
{
	[[NSNotificationCenter defaultCenter] removeObserver:self];
}

#pragma mark - Yükleme

- (void)reload
{
	self.loading = YES;
	self.errorMessage = nil;
	[self.tableView reloadData];
	[BSPurchases loadPurchasedApps:^(NSArray<NSDictionary *> *apps, NSString *errorMessage) {
		self.loading = NO;
		self.errorMessage = errorMessage;
		self.apps = [self withInstalledState:apps ?: @[]];
		[self applyFilter];
		[self.refreshControl endRefreshing];
		[self fetchStoreInfo];
	}];
}

- (NSArray *)withInstalledState:(NSArray<NSDictionary *> *)apps
{
	Class proxyClass = NSClassFromString(@"LSApplicationProxy");
	NSMutableArray *result = [NSMutableArray arrayWithCapacity:apps.count];
	for (NSDictionary *app in apps) {
		LSApplicationProxy *proxy = [proxyClass respondsToSelector:@selector(applicationProxyForIdentifier:)] ? [proxyClass applicationProxyForIdentifier:app[@"bundleId"]] : nil;
		NSMutableDictionary *copy = [app mutableCopy];
		copy[@"installed"] = @(proxy.bundleURL != nil);
		[result addObject:copy];
	}
	return result;
}

- (void)refreshInstalledState
{
	self.apps = [self withInstalledState:self.apps];
	[self applyFilter];
}

// Simge ve fiyat bilgisi App Store'dan (giriş gerektirmeyen arama servisi) tamamlanır.
- (void)fetchStoreInfo
{
	NSArray *ids = [self.apps valueForKey:@"appId"];
	if (ids.count == 0) return;
	[BSStore lookupAppsForAppIds:ids completion:^(NSDictionary<NSNumber *, NSDictionary *> *found) {
		if (found.count == 0) return;
		NSMutableArray *merged = [NSMutableArray arrayWithCapacity:self.apps.count];
		for (NSDictionary *app in self.apps) {
			NSDictionary *info = found[app[@"appId"]];
			if (!info) { [merged addObject:app]; continue; }
			NSMutableDictionary *copy = [app mutableCopy];
			for (NSString *key in @[@"artworkURL", @"paid", @"price", @"version"]) if (info[key]) copy[key] = info[key];
			if (!copy[@"seller"] && info[@"seller"]) copy[@"seller"] = info[@"seller"];
			copy[@"onStore"] = @YES;
			[merged addObject:copy];
		}
		self.apps = merged;
		[self applyFilter];
	}];
}

#pragma mark - Süzme

- (void)updateFilterButton
{
	__weak typeof(self) weakSelf = self;
	UIAction *all = [UIAction actionWithTitle:BSL(@"All purchased apps") image:nil identifier:nil handler:^(UIAction *a) {
		weakSelf.onlyNotInstalled = NO; [weakSelf updateFilterButton]; [weakSelf applyFilter];
	}];
	UIAction *missing = [UIAction actionWithTitle:BSL(@"Only apps not installed") image:nil identifier:nil handler:^(UIAction *a) {
		weakSelf.onlyNotInstalled = YES; [weakSelf updateFilterButton]; [weakSelf applyFilter];
	}];
	all.state = self.onlyNotInstalled ? UIMenuElementStateOff : UIMenuElementStateOn;
	missing.state = self.onlyNotInstalled ? UIMenuElementStateOn : UIMenuElementStateOff;
	NSString *icon = self.onlyNotInstalled ? @"line.3.horizontal.decrease.circle.fill" : @"line.3.horizontal.decrease.circle";
	self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:icon]
	                                                                           menu:[UIMenu menuWithTitle:@"" children:@[all, missing]]];
}

- (void)applyFilter
{
	NSString *query = [self.searchController.searchBar.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
	NSMutableArray *list = [NSMutableArray array];
	for (NSDictionary *app in self.apps) {
		if (self.onlyNotInstalled && [app[@"installed"] boolValue]) continue;
		if (query.length) {
			NSString *haystack = [NSString stringWithFormat:@"%@ %@ %@", app[@"name"] ?: @"", app[@"bundleId"] ?: @"", app[@"seller"] ?: @""];
			if ([haystack rangeOfString:query options:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch].location == NSNotFound) continue;
		}
		[list addObject:app];
	}
	self.visibleApps = list;
	[self.tableView reloadData];
}

- (void)updateSearchResultsForSearchController:(UISearchController *)searchController
{
	[self applyFilter];
}

#pragma mark - Tablo

- (BOOL)showsStatusRow
{
	return self.loading || self.errorMessage || self.visibleApps.count == 0;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
	return [self showsStatusRow] ? 1 : self.visibleApps.count;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section
{
	if (self.loading || self.errorMessage) return nil;
	if (self.visibleApps.count == self.apps.count) return BSLF(@"%lu apps", (unsigned long)self.apps.count);
	return BSLF(@"%lu / %lu apps", (unsigned long)self.visibleApps.count, (unsigned long)self.apps.count);
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section
{
	if (self.loading) return nil;
	return BSL(@"This list comes from the App Store's own records on this device. If an app is missing, open the App Store, go to your account > Purchased once, then pull down here to refresh.");
}

- (UIImage *)iconForApp:(NSDictionary *)app indexPath:(NSIndexPath *)indexPath
{
	UIImage *icon = [app[@"installed"] boolValue] ? BSInstalledAppIcon(app[@"bundleId"]) : nil;
	if (icon) return icon;
	NSString *url = app[@"artworkURL"];
	icon = BSCachedRemoteIcon(url);
	if (icon) return icon;
	if (url.length) {
		BSLoadRemoteIcon(url, ^(UIImage *image) {
			if (image && [self.tableView.indexPathsForVisibleRows containsObject:indexPath])
				[self.tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationNone];
		});
	}
	return BSPlaceholderIcon();
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
	UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"Cell" forIndexPath:indexPath];
	UIListContentConfiguration *content = [UIListContentConfiguration subtitleCellConfiguration];
	content.secondaryTextProperties.color = [UIColor secondaryLabelColor];
	cell.accessoryView = nil;

	if ([self showsStatusRow]) {
		cell.accessoryType = UITableViewCellAccessoryNone;
		cell.selectionStyle = UITableViewCellSelectionStyleNone;
		content.textProperties.color = [UIColor secondaryLabelColor];
		if (self.loading) {
			content.text = BSL(@"Reading purchased apps…");
			UIActivityIndicatorView *spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
			[spinner startAnimating];
			cell.accessoryView = spinner;
		} else if (self.errorMessage) {
			content.text = BSL(@"Couldn't read the purchased apps.");
			content.secondaryText = self.errorMessage;
		} else if (self.apps.count == 0) {
			content.text = BSL(@"No purchased apps found on this device.");
		} else {
			content.text = BSL(@"No matching apps.");
		}
		cell.contentConfiguration = content;
		return cell;
	}

	NSDictionary *app = self.visibleApps[indexPath.row];
	content.text = app[@"name"];
	NSMutableArray *details = [NSMutableArray array];
	if ([app[@"installed"] boolValue]) [details addObject:BSL(@"Installed")];
	if ([app[@"hidden"] boolValue]) [details addObject:BSL(@"Hidden")];
	if (app[@"purchased"]) [details addObject:[self.dateFormatter stringFromDate:app[@"purchased"]]];
	if (app[@"seller"]) [details addObject:app[@"seller"]];
	content.secondaryText = [details componentsJoinedByString:@" · "];
	content.secondaryTextProperties.numberOfLines = 1;
	content.image = [self iconForApp:app indexPath:indexPath];
	content.imageProperties.maximumSize = CGSizeMake(40, 40);
	content.imageProperties.reservedLayoutSize = CGSizeMake(40, 40);
	content.imageProperties.cornerRadius = 9;
	if ([BSFavorites isFavoriteApp:app[@"bundleId"]]) {
		UIImageView *star = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"star.fill"]];
		star.tintColor = [UIColor systemYellowColor];
		cell.accessoryView = star;
	}
	cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
	cell.selectionStyle = UITableViewCellSelectionStyleDefault;
	cell.contentConfiguration = content;
	return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
	[tableView deselectRowAtIndexPath:indexPath animated:YES];
	if ([self showsStatusRow]) {
		if (self.errorMessage) [self reload];
		return;
	}
	if (self.onSelect) self.onSelect(self.visibleApps[indexPath.row], [tableView cellForRowAtIndexPath:indexPath]);
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView leadingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath
{
	if ([self showsStatusRow]) return nil;
	NSDictionary *app = self.visibleApps[indexPath.row];
	BOOL favorite = [BSFavorites isFavoriteApp:app[@"bundleId"]];
	UIContextualAction *action = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal
	                                                                     title:favorite ? BSL(@"Unfavorite") : BSL(@"Favorite")
	                                                                   handler:^(UIContextualAction *a, UIView *view, void (^done)(BOOL)) {
		done(YES);
		dispatch_async(dispatch_get_main_queue(), ^{
			if (favorite) {
				[BSFavorites removeFavoriteApp:app[@"bundleId"]];
			} else {
				NSMutableDictionary *entry = [NSMutableDictionary dictionary];
				for (NSString *key in @[@"bundleId", @"name", @"appId", @"artworkURL"]) if (app[key]) entry[key] = app[key];
				[BSFavorites addFavoriteApp:entry];
			}
			[[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
			[self.tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationNone];
		});
	}];
	action.image = [UIImage systemImageNamed:favorite ? @"star.slash" : @"star.fill"];
	action.backgroundColor = favorite ? [UIColor systemGrayColor] : [UIColor systemYellowColor];
	UISwipeActionsConfiguration *config = [UISwipeActionsConfiguration configurationWithActions:@[action]];
	config.performsFirstActionWithFullSwipe = YES;
	return config;
}

@end
