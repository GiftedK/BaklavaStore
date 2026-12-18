#import "BSVersionPickerViewController.h"
#import "BSLocalization.h"
#import "BSFavorites.h"
#import "BSiTunesVersions.h"

typedef NS_ENUM(NSInteger, BSPickerSection) {
	BSPickerSectionFavorites = 0,
	BSPickerSectionAll,
	BSPickerSectionCount
};

static NSString *BSText(id value)
{
	return value ? [NSString stringWithFormat:@"%@", value] : nil;
}

@interface BSVersionPickerViewController () <UISearchResultsUpdating>
@property (nonatomic, copy) NSArray<NSDictionary *> *versions;
@property (nonatomic, copy) NSArray<NSDictionary *> *filtered;
@property (nonatomic, copy) NSArray<NSDictionary *> *favorites;   // bundle_version / external_identifier biçiminde
@property (nonatomic, copy) NSDictionary *appInfo;
@property (nonatomic, assign) long long appId;
@property (nonatomic, copy) BSVersionPickerCompletion completion;
@property (nonatomic, strong) UISearchController *searchController;
// iTunes'tan sonradan öğrenilen sürüm bilgileri: versionId -> {version, build, uploaded, size} (boş = bulunamadı)
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, NSDictionary *> *resolvedInfo;
@property (nonatomic, strong) NSMutableSet<NSNumber *> *pendingNames;
// Bilgisi bulunamayan sürümlerin nedeni: versionId -> kısa açıklama
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, NSString *> *problems;
@end

@implementation BSVersionPickerViewController

- (instancetype)initWithVersions:(NSArray<NSDictionary *> *)versions appInfo:(NSDictionary *)appInfo completion:(BSVersionPickerCompletion)completion
{
	self = [super initWithStyle:UITableViewStyleInsetGrouped];
	if (self) {
		// En yeni sürüm üstte görünsün.
		_versions = [[versions ?: @[] reverseObjectEnumerator] allObjects];
		_filtered = _versions;
		_appInfo = [appInfo copy] ?: @{};
		_appId = [_appInfo[@"appId"] respondsToSelector:@selector(longLongValue)] ? [_appInfo[@"appId"] longLongValue] : 0;
		_completion = [completion copy];
	}
	return self;
}

- (void)viewDidLoad
{
	[super viewDidLoad];
	self.title = BSL(@"Choose Version");
	[self.tableView registerClass:[UITableViewCell class] forCellReuseIdentifier:@"VersionCell"];
	self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel target:self action:@selector(cancelTapped)];

	self.searchController = [[UISearchController alloc] initWithSearchResultsController:nil];
	self.searchController.searchResultsUpdater = self;
	self.searchController.obscuresBackgroundDuringPresentation = NO;
	self.searchController.searchBar.placeholder = BSL(@"Search versions (e.g. 2.4)");
	self.navigationItem.searchController = self.searchController;
	self.navigationItem.hidesSearchBarWhenScrolling = NO;
	self.definesPresentationContext = YES;

	[self reloadFavorites];
	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(favoritesChanged) name:BSFavoritesDidChangeNotification object:nil];

	// Aşağı çekince bulunamayan sürümler tekrar sorulur.
	if (self.appId > 0) {
		UIRefreshControl *refresh = [UIRefreshControl new];
		[refresh addTarget:self action:@selector(retryUnknownVersions) forControlEvents:UIControlEventValueChanged];
		self.refreshControl = refresh;
	}
}

// Bilgisi bulunamayan sürümleri unut ve görünen satırları yeniden sor.
- (void)retryUnknownVersions
{
	[BSiTunesVersions forgetFailuresForAppId:self.appId];
	for (NSNumber *vid in self.problems.allKeys) [self.resolvedInfo removeObjectForKey:vid];
	[self.problems removeAllObjects];
	[self.tableView reloadData];
	[self.refreshControl endRefreshing];
}

- (void)retryVersion:(NSDictionary *)v
{
	NSNumber *vid = @([self versionIdOf:v]);
	[BSiTunesVersions forgetFailuresForAppId:self.appId];
	[self.resolvedInfo removeObjectForKey:vid];
	[self.problems removeObjectForKey:vid];
	[self.tableView reloadData];
}

- (void)dealloc
{
	[[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)viewDidDisappear:(BOOL)animated
{
	[super viewDidDisappear:animated];
	// Ekran kapandıysa sırada bekleyen numara isteklerine gerek yok.
	if (self.isBeingDismissed || self.navigationController.isBeingDismissed) [BSiTunesVersions cancelPendingVersionInfo];
}

#pragma mark - Sürüm bilgileri

// Sürümün bilinen bilgileri: listedeki değerler + sonradan öğrenilenler + önbellek
- (NSDictionary *)infoOf:(NSDictionary *)v
{
	NSMutableDictionary *info = [NSMutableDictionary dictionary];
	long long vid = [self versionIdOf:v];
	NSDictionary *cached = self.appId > 0 ? [BSiTunesVersions cachedInfoForAppId:self.appId versionId:vid] : nil;
	if (cached) [info addEntriesFromDictionary:cached];
	NSDictionary *resolved = self.resolvedInfo[@(vid)];
	if (resolved.count) [info addEntriesFromDictionary:resolved];
	if (v[@"bundle_version"] && ![v[@"bundle_version"] isEqual:@"?"]) info[@"version"] = [NSString stringWithFormat:@"%@", v[@"bundle_version"]];
	for (NSString *key in @[@"build", @"released", @"uploaded", @"size", @"dateSource"]) if (v[key]) info[key] = v[key];
	return info;
}

// Sürümün gösterilecek numarası (bilinmiyorsa nil)
- (NSString *)nameOf:(NSDictionary *)v
{
	return [self infoOf:v][@"version"];
}

// Bilgisi eksik sürümü iTunes'a sor; gelince satırı yenile.
- (void)resolveInfoIfNeeded:(NSDictionary *)v
{
	if (self.appId <= 0) return;
	NSDictionary *info = [self infoOf:v];
	if (info[@"version"] && [info[@"dateSource"] isEqual:@"infoplist"] && info[@"released"]) return;
	NSNumber *vid = @([self versionIdOf:v]);
	if (vid.longLongValue <= 0 || self.resolvedInfo[vid] || [self.pendingNames containsObject:vid]) return;
	if (!self.resolvedInfo) {
		self.resolvedInfo = [NSMutableDictionary dictionary];
		self.pendingNames = [NSMutableSet set];
		self.problems = [NSMutableDictionary dictionary];
	}
	[self.pendingNames addObject:vid];
	__weak typeof(self) weakSelf = self;
	[BSiTunesVersions resolveVersionInfo:vid.longLongValue appId:self.appId completion:^(NSDictionary *result, NSString *problem) {
		// Sonuç hemen (önbellekten) gelse bile tablo güncellemesi bir sonraki turda yapılsın.
		dispatch_async(dispatch_get_main_queue(), ^{
			BSVersionPickerViewController *me = weakSelf;
			if (!me) return;
			[me.pendingNames removeObject:vid];
			// İptal edildiyse (ikisi de nil) satır bir sonraki gösterimde tekrar sorulsun.
			if (!result && !problem) return;
			me.resolvedInfo[vid] = result ?: @{};
			if (problem && !result) me.problems[vid] = problem;
			else [me.problems removeObjectForKey:vid];
			NSMutableArray *paths = [NSMutableArray array];
			for (NSIndexPath *path in me.tableView.indexPathsForVisibleRows) {
				NSArray *items = [me itemsInSection:path.section];
				if (path.row < (NSInteger)items.count && [me versionIdOf:items[path.row]] == vid.longLongValue) [paths addObject:path];
			}
			if (paths.count) [me.tableView reloadRowsAtIndexPaths:paths withRowAnimation:UITableViewRowAnimationNone];
		});
	}];
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath
{
	NSArray *items = [self itemsInSection:indexPath.section];
	if (indexPath.row < (NSInteger)items.count) [self resolveInfoIfNeeded:items[indexPath.row]];
}

- (void)cancelTapped
{
	[self dismissViewControllerAnimated:YES completion:nil];
}

#pragma mark - Favoriler

- (void)reloadFavorites
{
	NSMutableArray *list = [NSMutableArray array];
	if (self.appId > 0) {
		for (NSDictionary *f in [BSFavorites favoriteVersionsForAppId:self.appId]) {
			[list addObject:@{@"bundle_version": BSText(f[@"version"]) ?: @"?",
			                  @"external_identifier": BSText(f[@"versionId"]) ?: @"0"}];
		}
	}
	self.favorites = list;
}

- (void)favoritesChanged
{
	[self reloadFavorites];
	[self.tableView reloadData];
}

- (long long)versionIdOf:(NSDictionary *)v
{
	return [BSText(v[@"external_identifier"]) longLongValue];
}

- (BOOL)isFavorite:(NSDictionary *)v
{
	return self.appId > 0 && [BSFavorites isFavoriteVersion:[self versionIdOf:v] appId:self.appId];
}

- (void)toggleFavorite:(NSDictionary *)v
{
	long long versionId = [self versionIdOf:v];
	if (self.appId <= 0 || versionId <= 0) return;
	if ([self isFavorite:v]) {
		[BSFavorites removeFavoriteVersion:versionId appId:self.appId];
	} else {
		NSMutableDictionary *entry = [NSMutableDictionary dictionary];
		entry[@"appId"] = @(self.appId);
		entry[@"versionId"] = @(versionId);
		entry[@"version"] = [self nameOf:v] ?: @"?";
		for (NSString *key in @[@"name", @"bundleId", @"artworkURL"])
			if ([self.appInfo[key] isKindOfClass:[NSString class]]) entry[key] = self.appInfo[key];
		[BSFavorites addFavoriteVersion:entry];
	}
	UIImpactFeedbackGenerator *haptic = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
	[haptic impactOccurred];
}

#pragma mark - Arama

- (void)updateSearchResultsForSearchController:(UISearchController *)searchController
{
	NSString *query = searchController.searchBar.text.lowercaseString;
	// Aramada build numarası da eşleşsin
	if (query.length == 0) {
		self.filtered = self.versions;
	} else {
		NSMutableArray *results = [NSMutableArray array];
		for (NSDictionary *v in self.versions) {
			NSDictionary *info = [self infoOf:v];
			NSString *haystack = [[NSString stringWithFormat:@"%@ %@ %@", info[@"version"] ?: @"", info[@"build"] ?: @"", v[@"external_identifier"] ?: @""] lowercaseString];
			if ([haystack containsString:query]) [results addObject:v];
		}
		self.filtered = results;
	}
	[self.tableView reloadData];
}

- (BOOL)isSearching
{
	return self.searchController.searchBar.text.length > 0;
}

#pragma mark - Tablo

- (NSArray<NSDictionary *> *)itemsInSection:(NSInteger)section
{
	if (section == BSPickerSectionFavorites) return [self isSearching] ? @[] : self.favorites;
	return self.filtered;
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView
{
	return BSPickerSectionCount;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
	return [self itemsInSection:section].count;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section
{
	if (section == BSPickerSectionFavorites)
		return [self itemsInSection:section].count ? BSL(@"Favorite Versions") : nil;
	if ([self isSearching])
		return [NSString stringWithFormat:BSL(@"%lu / %lu versions"), (unsigned long)self.filtered.count, (unsigned long)self.versions.count];
	return [NSString stringWithFormat:BSL(@"%lu versions found"), (unsigned long)self.versions.count];
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section
{
	if (section != BSPickerSectionAll || self.versions.count == 0) return nil;
	NSMutableArray *notes = [NSMutableArray array];
	if (self.appId > 0) [notes addObject:BSL(@"Swipe right on a version to add it to your favorites.")];
	if (self.sourceNote.length) [notes addObject:self.sourceNote];
	if (self.problems.count) [notes addObject:BSL(@"Pull down to try the unknown versions again. They can still be downloaded by their ID.")];
	[notes addObject:BSL(@"Version numbers, builds and dates are asked from iTunes as you scroll. They are read from each version's own IPA (its Info.plist), the same way ipatool does.")];
	return [notes componentsJoinedByString:@"\n\n"];
}

// Alt satır: Build · ID · tarih · boyut
- (NSString *)detailTextFor:(NSDictionary *)v info:(NSDictionary *)info
{
	static NSDateFormatter *formatter;
	static NSString *formatterLanguage;
	NSString *language = [BSLocalization currentLanguage];
	if (!formatter || ![formatterLanguage isEqualToString:language]) {
		formatter = [NSDateFormatter new];
		formatter.locale = [NSLocale localeWithLocaleIdentifier:language];
		// Apple tarihleri UTC'ye göre verir; yerel saat dilimiyle göstermek gece yüklenen sürümleri bir gün kaydırıyordu.
		formatter.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
		formatter.dateStyle = NSDateFormatterMediumStyle;
		formatter.timeStyle = NSDateFormatterNoStyle;
		formatterLanguage = language;
	}
	NSMutableArray *parts = [NSMutableArray array];
	if (info[@"build"]) [parts addObject:BSLF(@"Build %@", info[@"build"])];
	[parts addObject:[NSString stringWithFormat:@"ID: %@", v[@"external_identifier"] ?: @"?"]];
	// IPA'nın Info.plist tarihi (ipatool ile aynı); yoksa paketin Last-Modified tarihi
	NSDate *date = [info[@"released"] isKindOfClass:[NSDate class]] ? info[@"released"] : info[@"uploaded"];
	if ([date isKindOfClass:[NSDate class]]) [parts addObject:[formatter stringFromDate:date]];
	if ([info[@"size"] longLongValue] > 0)
		[parts addObject:[NSByteCountFormatter stringFromByteCount:[info[@"size"] longLongValue] countStyle:NSByteCountFormatterCountStyleFile]];
	return [parts componentsJoinedByString:@" · "];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
	UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"VersionCell" forIndexPath:indexPath];
	NSDictionary *v = [self itemsInSection:indexPath.section][indexPath.row];

	UIListContentConfiguration *content = [UIListContentConfiguration subtitleCellConfiguration];
	NSDictionary *info = [self infoOf:v];
	NSString *name = info[@"version"];
	BOOL failed = self.resolvedInfo[@([self versionIdOf:v])] && ![self.pendingNames containsObject:@([self versionIdOf:v])] && !name;
	content.text = name ?: (failed ? BSL(@"Unknown version") : BSL(@"Looking up version…"));
	NSString *detail = [self detailTextFor:v info:info];
	NSString *problem = failed ? self.problems[@([self versionIdOf:v])] : nil;
	content.secondaryText = problem.length ? [NSString stringWithFormat:@"%@\n%@", detail, problem] : detail;
	content.textProperties.font = [UIFont monospacedDigitSystemFontOfSize:16 weight:UIFontWeightMedium];
	content.secondaryTextProperties.color = [UIColor secondaryLabelColor];
	if ([self isFavorite:v]) {
		content.image = [UIImage systemImageNamed:@"star.fill"];
		content.imageProperties.tintColor = [UIColor systemYellowColor];
	}
	cell.contentConfiguration = content;
	cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
	return cell;
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView leadingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath
{
	if (self.appId <= 0) return nil;
	NSDictionary *v = [self itemsInSection:indexPath.section][indexPath.row];
	BOOL favorite = [self isFavorite:v];
	UIContextualAction *action = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal
	                                                                     title:favorite ? BSL(@"Unfavorite") : BSL(@"Favorite")
	                                                                   handler:^(UIContextualAction *a, UIView *view, void (^done)(BOOL)) {
		done(YES);
		// Kaydırma animasyonu bitince tablo yenilensin.
		dispatch_async(dispatch_get_main_queue(), ^{ [self toggleFavorite:v]; });
	}];
	action.image = [UIImage systemImageNamed:favorite ? @"star.slash" : @"star.fill"];
	action.backgroundColor = favorite ? [UIColor systemGrayColor] : [UIColor systemYellowColor];
	UISwipeActionsConfiguration *config = [UISwipeActionsConfiguration configurationWithActions:@[action]];
	config.performsFirstActionWithFullSwipe = YES;
	return config;
}

- (UIContextMenuConfiguration *)tableView:(UITableView *)tableView contextMenuConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath point:(CGPoint)point
{
	NSDictionary *v = [self itemsInSection:indexPath.section][indexPath.row];
	return [UIContextMenuConfiguration configurationWithIdentifier:nil previewProvider:nil actionProvider:^UIMenu *(NSArray<UIMenuElement *> *suggested) {
		NSMutableArray *actions = [NSMutableArray array];
		if (self.appId > 0) {
			BOOL favorite = [self isFavorite:v];
			[actions addObject:[UIAction actionWithTitle:favorite ? BSL(@"Remove from Favorites") : BSL(@"Add to Favorites")
			                                       image:[UIImage systemImageNamed:favorite ? @"star.slash" : @"star"]
			                                  identifier:nil handler:^(UIAction *a) { [self toggleFavorite:v]; }]];
		}
		[actions addObject:[UIAction actionWithTitle:BSL(@"Copy version ID") image:[UIImage systemImageNamed:@"doc.on.doc"] identifier:nil handler:^(UIAction *a) {
			[UIPasteboard generalPasteboard].string = BSText(v[@"external_identifier"]) ?: @"";
		}]];
		if (self.problems[@([self versionIdOf:v])]) {
			[actions addObject:[UIAction actionWithTitle:BSL(@"Try again") image:[UIImage systemImageNamed:@"arrow.clockwise"] identifier:nil handler:^(UIAction *a) {
				[self retryVersion:v];
			}]];
		}
		return [UIMenu menuWithTitle:@"" children:actions];
	}];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
	[tableView deselectRowAtIndexPath:indexPath animated:YES];
	NSDictionary *selected = [self itemsInSection:indexPath.section][indexPath.row];
	NSString *name = [self nameOf:selected];
	if (name && !selected[@"bundle_version"]) {
		NSMutableDictionary *named = [selected mutableCopy];
		named[@"bundle_version"] = name;
		selected = named;
	}
	BSVersionPickerCompletion completion = self.completion;
	[self dismissViewControllerAnimated:YES completion:^{
		if (completion) completion(selected);
	}];
}

@end
