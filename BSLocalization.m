#import "BSLocalization.h"

NSString *const BSLanguageDidChangeNotification = @"BSLanguageDidChangeNotification";
static NSString *const kBSLanguageKey = @"BSLanguage";

static NSString *bs_language = nil;
static NSDictionary<NSString *, NSString *> *bs_table = nil;

@implementation BSLocalization

+ (NSString *)pathForLanguage:(NSString *)language
{
	return [[NSBundle mainBundle] pathForResource:[@"Localizable-" stringByAppendingString:language] ofType:@"strings"];
}

+ (NSArray<NSString *> *)availableLanguages
{
	NSMutableArray *list = [NSMutableArray arrayWithObject:@"en"];
	NSArray *files = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:[NSBundle mainBundle].bundlePath error:nil];
	for (NSString *name in files) {
		if (![name hasPrefix:@"Localizable-"] || ![name hasSuffix:@".strings"]) continue;
		NSString *code = [[name substringFromIndex:@"Localizable-".length] stringByDeletingPathExtension];
		if (code.length && ![list containsObject:code]) [list addObject:code];
	}
	return list;
}

+ (NSString *)preferredLanguage
{
	NSString *lang = [[NSUserDefaults standardUserDefaults] stringForKey:kBSLanguageKey];
	return lang.length ? lang : nil;
}

+ (NSString *)resolveLanguage
{
	NSArray *available = [self availableLanguages];
	NSString *chosen = [self preferredLanguage];
	if (chosen && [available containsObject:chosen]) return chosen;
	// Otomatik: cihazın tercih ettiği dillerden ilk bulunan
	for (NSString *pref in [NSLocale preferredLanguages]) {
		NSString *code = [[pref componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"-_"]] firstObject].lowercaseString;
		if ([available containsObject:code]) return code;
	}
	return @"en";
}

+ (void)loadIfNeeded
{
	@synchronized (self) {
		if (bs_language) return;
		bs_language = [self resolveLanguage];
		NSDictionary *table = nil;
		if (![bs_language isEqualToString:@"en"]) {
			NSString *path = [self pathForLanguage:bs_language];
			NSData *data = path ? [NSData dataWithContentsOfFile:path] : nil;
			id plist = data ? [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:nil] : nil;
			if ([plist isKindOfClass:[NSDictionary class]]) table = plist;
		}
		bs_table = table ?: @{};
	}
}

+ (NSString *)currentLanguage
{
	[self loadIfNeeded];
	return bs_language;
}

+ (void)setPreferredLanguage:(NSString *)language
{
	NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
	if (language.length) [d setObject:language forKey:kBSLanguageKey];
	else [d removeObjectForKey:kBSLanguageKey];
	@synchronized (self) {
		bs_language = nil;
		bs_table = nil;
	}
	[self loadIfNeeded];
	[[NSNotificationCenter defaultCenter] postNotificationName:BSLanguageDidChangeNotification object:nil];
}

+ (NSString *)displayNameForLanguage:(NSString *)language
{
	NSString *name = [[NSLocale localeWithLocaleIdentifier:language] localizedStringForLanguageCode:language];
	if (name.length == 0) return language;
	return [[name substringToIndex:1].uppercaseString stringByAppendingString:[name substringFromIndex:1]];
}

+ (NSString *)lookup:(NSString *)key
{
	[self loadIfNeeded];
	NSString *value = nil;
	@synchronized (self) { value = bs_table[key]; }
	return [value isKindOfClass:[NSString class]] && value.length ? value : key;
}

@end

NSString *BSL(NSString *key)
{
	if (key.length == 0) return key;
	return [BSLocalization lookup:key];
}
