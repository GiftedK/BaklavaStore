#import "BSiTunesVersions.h"
#import "BSLocalization.h"
#import "BSIPALibrary.h"
#import <dlfcn.h>
#import <objc/runtime.h>
#import "BSRemoteZip.h"
#import "BSZipReader.h"
#import <UIKit/UIKit.h>

// StoreServices / iTunesStore (gizli). Sınıflar çalışma anında bulunur.
@interface SSMutableURLRequestProperties : NSObject
- (void)setURL:(NSURL *)url;
- (void)setURLBagKey:(NSString *)key;
- (void)setHTTPMethod:(NSString *)method;
- (void)setHTTPBody:(NSData *)body;
- (void)setHTTPHeaders:(NSDictionary *)headers;
- (void)setITunesStoreRequest:(BOOL)value;
- (void)setShouldSendSecureToken:(BOOL)value;
- (void)setShouldAddKBSyncData:(BOOL)value;
- (void)setShouldProcessProtocol:(BOOL)value;
- (void)setShouldSetCookies:(BOOL)value;
- (void)setTimeoutInterval:(double)value;
@end

@interface SSURLConnectionRequest : NSObject
- (instancetype)initWithRequestProperties:(id)properties;
- (void)setSendsResponseForHTTPFailures:(BOOL)value;
- (void)startWithConnectionResponseBlock:(void (^)(id response, NSError *error))block;
@end

@interface SSURLConnectionResponse : NSObject
- (NSData *)bodyData;
- (long long)statusCode;
@end

@interface AMSDevice : NSObject
+ (NSString *)deviceGUID;
@end

@interface SSLockdown : NSObject
+ (instancetype)sharedInstance;
- (CFStringRef)copyDeviceGUID;
@end

@interface ISDevice : NSObject
+ (instancetype)sharedInstance;
- (NSString *)guid;
@end

@implementation BSiTunesVersions

#pragma mark - Günlük

+ (NSString *)logPath
{
	// IPA Kütüphanesi ile aynı klasör: Documents/BaklavaStore
	return [[BSIPALibrary directory].stringByDeletingLastPathComponent stringByAppendingPathComponent:@"itunes-log.txt"];
}

+ (void)log:(NSString *)format, ...
{
	va_list args;
	va_start(args, format);
	NSString *line = [[NSString alloc] initWithFormat:format arguments:args];
	va_end(args);

	static dispatch_queue_t queue;
	static NSDateFormatter *formatter;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		queue = dispatch_queue_create("BaklavaStore.itunes-log", DISPATCH_QUEUE_SERIAL);
		formatter = [NSDateFormatter new];
		formatter.dateFormat = @"yyyy-MM-dd HH:mm:ss";
	});
	NSString *stamped = [NSString stringWithFormat:@"[%@] %@\n", [formatter stringFromDate:[NSDate date]], line];
	dispatch_async(queue, ^{
		NSString *path = [self logPath];
		NSFileManager *fm = [NSFileManager defaultManager];
		[fm createDirectoryAtPath:path.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
		// Dosya çok büyümesin: 256 KB'yi geçerse sadece son 128 KB kalsın (hatanın olduğu son kayıtlar kaybolmasın).
		unsigned long long fileSize = [[fm attributesOfItemAtPath:path error:nil] fileSize];
		if (fileSize > 256 * 1024) {
			NSFileHandle *reader = [NSFileHandle fileHandleForReadingAtPath:path];
			[reader seekToFileOffset:fileSize - 128 * 1024];
			NSData *rest = [reader readDataToEndOfFile];
			[reader closeFile];
			// Yarım kalan ilk satırı at
			NSRange newline = [rest rangeOfData:[NSData dataWithBytes:"\n" length:1] options:0 range:NSMakeRange(0, rest.length)];
			if (newline.location != NSNotFound) rest = [rest subdataWithRange:NSMakeRange(NSMaxRange(newline), rest.length - NSMaxRange(newline))];
			NSMutableData *trimmed = [[@"[…eski kayıtlar silindi…]\n" dataUsingEncoding:NSUTF8StringEncoding] mutableCopy];
			[trimmed appendData:rest];
			[trimmed writeToFile:path atomically:YES];
		}
		if (![fm fileExistsAtPath:path]) [fm createFileAtPath:path contents:nil attributes:nil];
		NSFileHandle *handle = [NSFileHandle fileHandleForWritingAtPath:path];
		[handle seekToEndOfFile];
		[handle writeData:[stamped dataUsingEncoding:NSUTF8StringEncoding]];
		[handle closeFile];
	});
}

#pragma mark - Hazırlık

+ (BOOL)loadFrameworks
{
	if (!NSClassFromString(@"SSURLConnectionRequest"))
		dlopen("/System/Library/PrivateFrameworks/StoreServices.framework/StoreServices", RTLD_NOW);
	if (!NSClassFromString(@"ISDevice"))
		dlopen("/System/Library/PrivateFrameworks/iTunesStore.framework/iTunesStore", RTLD_NOW);
	return NSClassFromString(@"SSURLConnectionRequest") && NSClassFromString(@"SSMutableURLRequestProperties");
}

// Teşhis: App Store kütüphanelerinde adında "guid" geçen metodları ve ayar dosyalarındaki
// GUID anahtarlarını günlüğe yazar. Uygulama her açıldığında bir kez çalışır.
+ (void)logGUIDDiagnostics
{
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		NSArray *images = @[
			@"/System/Library/PrivateFrameworks/AppleMediaServices.framework/AppleMediaServices",
			@"/System/Library/PrivateFrameworks/StoreServices.framework/StoreServices",
			@"/System/Library/PrivateFrameworks/iTunesStore.framework/iTunesStore",
			@"/System/Library/PrivateFrameworks/AppStoreDaemon.framework/AppStoreDaemon",
		];
		for (NSString *image in images) {
			void *handle = dlopen(image.fileSystemRepresentation, RTLD_NOW);
			if (!handle) { [self log:@"teşhis: %@ yüklenemedi", image.lastPathComponent]; continue; }
			unsigned int classCount = 0;
			const char **names = objc_copyClassNamesForImage(image.fileSystemRepresentation, &classCount);
			NSMutableArray *found = [NSMutableArray array];
			for (unsigned int c = 0; c < classCount; c++) {
				Class cls = objc_getClass(names[c]);
				if (!cls) continue;
				for (int meta = 0; meta < 2; meta++) {
					Class target = meta ? object_getClass(cls) : cls;
					unsigned int methodCount = 0;
					Method *methods = class_copyMethodList(target, &methodCount);
					for (unsigned int m = 0; m < methodCount; m++) {
						NSString *sel = NSStringFromSelector(method_getName(methods[m]));
						if ([sel rangeOfString:@"guid" options:NSCaseInsensitiveSearch].location != NSNotFound)
							[found addObject:[NSString stringWithFormat:@"%c[%s %@]", meta ? '+' : '-', names[c], sel]];
					}
					free(methods);
				}
			}
			free(names);
			[self log:@"teşhis: %@ (%u sınıf): %@", image.lastPathComponent, classCount,
			          found.count ? [found componentsJoinedByString:@" "] : @"(guid metodu yok)"];
		}
		// Ayar dosyalarındaki GUID anahtarları (değerin sadece uzunluğu ve ilk 4 karakteri yazılır)
		NSString *prefs = @"/var/mobile/Library/Preferences";
		for (NSString *file in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:prefs error:nil]) {
			if (![file hasPrefix:@"com.apple."] || ![file hasSuffix:@".plist"]) continue;
			NSString *lower = file.lowercaseString;
			if ([lower rangeOfString:@"store"].location == NSNotFound && [lower rangeOfString:@"media"].location == NSNotFound &&
			    [lower rangeOfString:@"itunes"].location == NSNotFound && [lower rangeOfString:@"ams"].location == NSNotFound) continue;
			NSDictionary *plist = [NSDictionary dictionaryWithContentsOfFile:[prefs stringByAppendingPathComponent:file]];
			[plist enumerateKeysAndObjectsUsingBlock:^(NSString *key, id value, BOOL *stop) {
				if (![key isKindOfClass:[NSString class]] || [key rangeOfString:@"guid" options:NSCaseInsensitiveSearch].location == NSNotFound) return;
				NSString *text = [value description];
				[self log:@"teşhis: %@ -> %@ = %@… (%lu karakter)", file, key, text.length > 4 ? [text substringToIndex:4] : text, (unsigned long)text.length];
			}];
		}
	});
}

// App Store'un bu cihaz için kullandığı GUID. Apple, isteğin GUID'inin hesaba kayıtlı cihazla eşleşmesini bekler.
// source: GUID'in nereden alındığı (günlük için)
// GUID'e benzeyen geçerli bir metin mi?
static NSString *BSValidGUID(id value)
{
	if (![value isKindOfClass:[NSString class]]) return nil;
	NSString *text = [value stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
	if (text.length < 12) return nil;
	// "00000000-0000..." gibi tamamen sıfır olan değerler geçersiz
	NSString *digits = [[text stringByReplacingOccurrencesOfString:@"-" withString:@""] stringByReplacingOccurrencesOfString:@"0" withString:@""];
	return digits.length ? text : nil;
}

+ (NSString *)deviceGUID:(NSString **)source
{
	// 1) App Store servisinin (appstored) ayar dosyası: ArcadeDeviceGUID = cihazın UDID'si
	for (NSString *path in @[@"/var/mobile/Library/Preferences/com.apple.appstored.plist",
	                         @"/var/mobile/Library/Preferences/com.apple.itunesstored.plist"]) {
		NSDictionary *prefs = [NSDictionary dictionaryWithContentsOfFile:path];
		for (NSString *key in @[@"ArcadeDeviceGUID", @"DeviceGUID", @"GUID", @"guid"]) {
			NSString *guid = BSValidGUID(prefs[key]);
			if (guid) { *source = [NSString stringWithFormat:@"%@ (%@)", path.lastPathComponent, key]; return guid; }
		}
	}
	[self log:@"GUID: ayar dosyalarında bulunamadı"];

	// 2) MobileGestalt: UniqueDeviceID (UDID)
	void *mg = dlopen("/usr/lib/libMobileGestalt.dylib", RTLD_NOW);
	CFTypeRef (*MGCopyAnswer)(CFStringRef) = mg ? (CFTypeRef (*)(CFStringRef))dlsym(mg, "MGCopyAnswer") : NULL;
	if (MGCopyAnswer) {
		id udid = CFBridgingRelease(MGCopyAnswer(CFSTR("UniqueDeviceID")));
		NSString *guid = BSValidGUID(udid);
		if (guid) { *source = @"MobileGestalt UniqueDeviceID"; return guid; }
		[self log:@"GUID: MobileGestalt boş döndü (yetki gerekebilir)"];
	}

	// 3) AppleMediaServices
	if (!NSClassFromString(@"AMSDevice"))
		dlopen("/System/Library/PrivateFrameworks/AppleMediaServices.framework/AppleMediaServices", RTLD_NOW);
	Class ams = NSClassFromString(@"AMSDevice");
	if ([ams respondsToSelector:@selector(deviceGUID)]) {
		id value = [ams deviceGUID];
		NSString *guid = BSValidGUID(value);
		if (guid) { *source = @"AMSDevice"; return guid; }
		[self log:@"GUID: AMSDevice -> %@", value ? NSStringFromClass([value class]) : @"nil"];
	}
	// 4) iTunesStore
	Class deviceClass = NSClassFromString(@"ISDevice");
	if ([deviceClass respondsToSelector:@selector(sharedInstance)]) {
		id device = [deviceClass sharedInstance];
		id value = [device respondsToSelector:@selector(guid)] ? [device guid] : nil;
		NSString *guid = BSValidGUID(value);
		if (guid) { *source = @"ISDevice"; return guid; }
		[self log:@"GUID: ISDevice -> %@", device ? (value ? NSStringFromClass([value class]) : @"nil") : @"sharedInstance nil"];
	}
	// 5) StoreServices lockdown
	Class lockdownClass = NSClassFromString(@"SSLockdown");
	id lockdown = [lockdownClass respondsToSelector:@selector(sharedInstance)] ? [lockdownClass sharedInstance] : nil;
	if ([lockdown respondsToSelector:@selector(copyDeviceGUID)]) {
		CFStringRef (*copyGUID)(id, SEL) = (CFStringRef (*)(id, SEL))[lockdown methodForSelector:@selector(copyDeviceGUID)];
		NSString *guid = BSValidGUID(CFBridgingRelease(copyGUID(lockdown, @selector(copyDeviceGUID))));
		if (guid) { *source = @"SSLockdown"; return guid; }
		[self log:@"GUID: SSLockdown boş döndü"];
	} else {
		[self log:@"GUID: SSLockdown %@", lockdown ? @"copyDeviceGUID yok" : @"sharedInstance nil"];
	}

	// Bulunamazsa cihaza özgü bir değer (doğru cihaz GUID'i değildir; Apple reddedebilir)
	*source = @"yedek (identifierForVendor)";
	NSString *vendor = [UIDevice currentDevice].identifierForVendor.UUIDString ?: @"BAKLAVASTORE000";
	NSString *hex = [[vendor stringByReplacingOccurrencesOfString:@"-" withString:@""] uppercaseString];
	return hex.length > 12 ? [hex substringToIndex:12] : hex;
}

#pragma mark - İstek

typedef void (^BSAttemptCompletion)(NSDictionary *plist, NSString *problem);

// Tek bir deneme: properties hazırlanır, itunesstored'a gönderilir, cevap plist olarak döner.
+ (void)sendAttempt:(NSString *)name configure:(void (^)(SSMutableURLRequestProperties *p))configure body:(NSData *)body completion:(BSAttemptCompletion)completion
{
	SSMutableURLRequestProperties *properties = [[NSClassFromString(@"SSMutableURLRequestProperties") alloc] init];
	@try {
		configure(properties);
		[properties setHTTPMethod:@"POST"];
		[properties setHTTPBody:body];
		[properties setHTTPHeaders:@{@"Content-Type": @"application/x-apple-plist"}];
		[properties setITunesStoreRequest:YES];
		[properties setShouldSendSecureToken:YES];      // hesap anahtarı (X-Token)
		[properties setShouldAddKBSyncData:YES];        // kbsync: indirme isteklerinde gerekli
		[properties setShouldProcessProtocol:NO];       // cevabı App Store işlemesin: indirme/pencere yok
		[properties setShouldSetCookies:YES];
		[properties setTimeoutInterval:20];
	} @catch (NSException *e) {
		[self log:@"%@: istek hazırlanamadı: %@", name, e.reason];
		completion(nil, BSLF(@"Couldn't prepare the request (%@).", e.reason));
		return;
	}

	SSURLConnectionRequest *request = [[NSClassFromString(@"SSURLConnectionRequest") alloc] initWithRequestProperties:properties];
	if (![request respondsToSelector:@selector(startWithConnectionResponseBlock:)]) {
		[self log:@"%@: startWithConnectionResponseBlock yok", name];
		completion(nil, BSL(@"This iOS version doesn't support the request."));
		return;
	}
	if ([request respondsToSelector:@selector(setSendsResponseForHTTPFailures:)]) [request setSendsResponseForHTTPFailures:YES];

	[self log:@"%@: gönderiliyor", name];
	__block BOOL finished = NO;
	void (^finish)(NSDictionary *, NSString *) = ^(NSDictionary *plist, NSString *problem) {
		@synchronized (self) {
			if (finished) return;
			finished = YES;
		}
		completion(plist, problem);
	};
	// Cevap hiç gelmezse takılı kalmasın.
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(25 * NSEC_PER_SEC)), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
		if (!finished) [self log:@"%@: zaman aşımı", name];
		finish(nil, BSL(@"The App Store service didn't answer in time."));
	});

	@try {
		[request startWithConnectionResponseBlock:^(id response, NSError *error) {
			if (error) {
				[self log:@"%@: hata %@ (%ld) %@", name, error.domain, (long)error.code, error.localizedDescription];
				finish(nil, error.localizedDescription);
				return;
			}
			long long status = [response respondsToSelector:@selector(statusCode)] ? [response statusCode] : -1;
			NSData *data = [response respondsToSelector:@selector(bodyData)] ? [response bodyData] : nil;
			[self log:@"%@: HTTP %lld, %lu bayt", name, status, (unsigned long)data.length];
			if (status != 200 && data.length) {
				NSString *preview = [[NSString alloc] initWithData:[data subdataWithRange:NSMakeRange(0, MIN(data.length, (NSUInteger)400))] encoding:NSUTF8StringEncoding];
				[self log:@"%@: cevabın başı: %@", name, preview ?: @"(metin değil)"];
			}
			id plist = data.length ? [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:nil] : nil;
			if (![plist isKindOfClass:[NSDictionary class]]) {
				NSString *preview = data.length ? [[NSString alloc] initWithData:[data subdataWithRange:NSMakeRange(0, MIN(data.length, (NSUInteger)600))] encoding:NSUTF8StringEncoding] : @"(boş)";
				[self log:@"%@: cevap plist değil: %@", name, preview ?: @"(okunamadı)"];
				finish(nil, BSLF(@"Unexpected answer from the App Store (HTTP %lld).", status));
				return;
			}
			finish(plist, nil);
		}];
	} @catch (NSException *e) {
		[self log:@"%@: başlatılamadı: %@", name, e.reason];
		finish(nil, e.reason);
	}
}

// Cevaptan sürüm listesi; yoksa nedenini döndürür.
+ (NSArray<NSNumber *> *)versionIdsFromPlist:(NSDictionary *)plist name:(NSString *)name latest:(NSString **)latest latestId:(long long *)latestId problem:(NSString **)problem
{
	NSString *failure = [plist[@"failureType"] description];
	NSString *message = [plist[@"customerMessage"] isKindOfClass:[NSString class]] ? plist[@"customerMessage"] : nil;
	NSArray *songs = [plist[@"songList"] isKindOfClass:[NSArray class]] ? plist[@"songList"] : nil;
	NSDictionary *item = [songs.firstObject isKindOfClass:[NSDictionary class]] ? songs.firstObject : nil;
	NSDictionary *meta = [item[@"metadata"] isKindOfClass:[NSDictionary class]] ? item[@"metadata"] : nil;
	[self log:@"%@: failureType=%@ customerMessage=%@ songList=%lu anahtarlar=%@", name, failure ?: @"-", message ?: @"-",
	          (unsigned long)songs.count, [[plist.allKeys sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@","]];

	NSMutableArray *ids = [NSMutableArray array];
	NSArray *raw = [meta[@"softwareVersionExternalIdentifiers"] isKindOfClass:[NSArray class]] ? meta[@"softwareVersionExternalIdentifiers"] : nil;
	for (id value in raw) {
		long long n = [value respondsToSelector:@selector(longLongValue)] ? [value longLongValue] : 0;
		if (n > 0) [ids addObject:@(n)];
	}
	if (ids.count) {
		if (latest && [meta[@"bundleShortVersionString"] isKindOfClass:[NSString class]]) *latest = meta[@"bundleShortVersionString"];
		if (latestId && [meta[@"softwareVersionExternalIdentifier"] respondsToSelector:@selector(longLongValue)]) *latestId = [meta[@"softwareVersionExternalIdentifier"] longLongValue];
		[self log:@"%@: %lu sürüm ID'si alındı", name, (unsigned long)ids.count];
		return ids;
	}
	if ([failure isEqualToString:@"9610"]) *problem = BSL(@"This Apple ID doesn't own this app yet. Download it once from the App Store, then try again.");
	else if ([failure isEqualToString:@"2034"] || [failure isEqualToString:@"2042"]) *problem = BSL(@"Sign in to the App Store on this device first.");
	else if ([failure isEqualToString:@"5002"]) *problem = BSL(@"Apple didn't accept the request from this device (error 5002). Open the App Store once, then try again.");
	else if (message.length) *problem = message;
	else *problem = failure.length ? BSLF(@"The App Store returned error %@.", failure) : BSL(@"The App Store didn't return a version list.");
	return nil;
}

// Denemeleri sırayla çalıştırır; ilk başarılı listede durur.
+ (void)runAttempts:(NSArray *)attempts index:(NSUInteger)index body:(NSData *)body firstProblem:(NSString *)firstProblem
               done:(void (^)(NSArray *, NSString *, long long, NSString *))done
{
	if (index >= attempts.count) { done(nil, nil, 0, firstProblem ?: BSL(@"The App Store didn't return a version list.")); return; }
	NSString *name = attempts[index][0];
	void (^configure)(SSMutableURLRequestProperties *) = attempts[index][1];
	[self sendAttempt:name configure:configure body:body completion:^(NSDictionary *plist, NSString *problem) {
		NSString *latest = nil; long long latestId = 0; NSString *reason = problem;
		NSArray *ids = plist ? [self versionIdsFromPlist:plist name:name latest:&latest latestId:&latestId problem:&reason] : nil;
		if (ids) { done(ids, latest, latestId, nil); return; }
		[self runAttempts:attempts index:index + 1 body:body firstProblem:firstProblem ?: reason done:done];
	}];
}

// GUID bir kez bulunur ve saklanır.
+ (NSString *)cachedGUID
{
	static NSString *guid;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		NSString *source = nil;
		guid = [self deviceGUID:&source];
		[self log:@"GUID: %@… (%lu karakter, kaynak: %@)", guid.length > 4 ? [guid substringToIndex:4] : guid, (unsigned long)guid.length, source];
	});
	return guid;
}

+ (NSData *)bodyForAppId:(long long)appId versionId:(long long)versionId guid:(NSString *)guid
{
	NSMutableDictionary *payload = [@{@"creditDisplay": @"", @"guid": guid,
	                                  @"salableAdamId": [NSString stringWithFormat:@"%lld", appId], @"serialNumber": @"0"} mutableCopy];
	if (versionId > 0) payload[@"externalVersionId"] = [NSString stringWithFormat:@"%lld", versionId];
	return [NSPropertyListSerialization dataWithPropertyList:payload format:NSPropertyListXMLFormat_v1_0 options:0 error:nil];
}

+ (void)fetchVersionIdsForAppId:(long long)appId completion:(void (^)(NSArray<NSNumber *> *, NSString *, long long, NSString *))completion
{
	void (^done)(NSArray *, NSString *, long long, NSString *) = ^(NSArray *ids, NSString *latest, long long latestId, NSString *problem) {
		dispatch_async(dispatch_get_main_queue(), ^{ completion(ids, latest, latestId, problem); });
	};
	if (appId <= 0) { done(nil, nil, 0, BSL(@"Invalid app ID.")); return; }

	dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
		if (![self loadFrameworks]) {
			[self log:@"StoreServices yüklenemedi"];
			done(nil, nil, 0, BSL(@"Couldn't load StoreServices."));
			return;
		}
		// Teşhis gerekirse: [self logGUIDDiagnostics];
		NSString *guid = [self cachedGUID];
		[self log:@"--- Uygulama %lld için iTunes sürüm listesi (iOS %@)", appId, [UIDevice currentDevice].systemVersion];
		NSData *body = [self bodyForAppId:appId versionId:0 guid:guid];

		// Denemeler sırayla, ilk başarılı olanda durulur. Cihazda çalışan volumeStore önce;
		// App Store'un yeniden indirme adresi (şimdilik HTTP 500 veriyor) yedek olarak kalır.
		NSString *volumeURL = [NSString stringWithFormat:@"https://buy.itunes.apple.com/WebObjects/MZFinance.woa/wa/volumeStoreDownloadProduct?guid=%@", guid];
		NSString *redownloadURL = [NSString stringWithFormat:@"https://downloaddispatch.itunes.apple.com/r/redownload?guid=%@", guid];
		NSArray *attempts = @[
			@[@"volumeStore", [^(SSMutableURLRequestProperties *p) { [p setURL:[NSURL URLWithString:volumeURL]]; } copy]],
			@[@"redownload", [^(SSMutableURLRequestProperties *p) { [p setURL:[NSURL URLWithString:redownloadURL]]; } copy]],
		];
		[self runAttempts:attempts index:0 body:body firstProblem:nil done:done];
	});
}

#pragma mark - Tek sürümün bilgisi

// Apple'ın bir sürüm için verdiği indirme kaydı (songList[0]): URL, sinfs, metadata, md5.
// versionId 0 ise en güncel sürüm. completion ana thread'de.
+ (void)fetchItemForAppId:(long long)appId versionId:(long long)versionId completion:(void (^)(NSDictionary *, NSString *))completion
{
	void (^done)(NSDictionary *, NSString *) = ^(NSDictionary *item, NSString *problem) {
		dispatch_async(dispatch_get_main_queue(), ^{ completion(item, problem); });
	};
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
		if (![self loadFrameworks]) { done(nil, BSL(@"Couldn't load StoreServices.")); return; }
		NSString *guid = [self cachedGUID];
		NSString *url = [NSString stringWithFormat:@"https://buy.itunes.apple.com/WebObjects/MZFinance.woa/wa/volumeStoreDownloadProduct?guid=%@", guid];
		[self sendAttempt:[NSString stringWithFormat:@"sürüm %lld", versionId] configure:^(SSMutableURLRequestProperties *p) {
			[p setURL:[NSURL URLWithString:url]];
		} body:[self bodyForAppId:appId versionId:versionId guid:guid] completion:^(NSDictionary *plist, NSString *problem) {
			NSArray *songs = [plist[@"songList"] isKindOfClass:[NSArray class]] ? plist[@"songList"] : nil;
			NSDictionary *item = [songs.firstObject isKindOfClass:[NSDictionary class]] ? songs.firstObject : nil;
			if (item) {
				NSDictionary *meta = [item[@"metadata"] isKindOfClass:[NSDictionary class]] ? item[@"metadata"] : nil;
				id returned = meta[@"softwareVersionExternalIdentifier"];
				if (versionId > 0 && [returned respondsToSelector:@selector(longLongValue)] && [returned longLongValue] != versionId)
					[self log:@"sürüm %lld: Apple farklı bir sürüm kaydı döndürdü (%@)", versionId, returned];
				if (![item[@"URL"] isKindOfClass:[NSString class]])
					[self log:@"sürüm %lld: kayıtta indirme adresi yok (anahtarlar: %@)", versionId, [[item.allKeys sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@","]];
				done(item, nil);
				return;
			}
			NSString *reason = problem;
			if (plist) [self versionIdsFromPlist:plist name:[NSString stringWithFormat:@"sürüm %lld", versionId] latest:NULL latestId:NULL problem:&reason];
			done(nil, reason ?: BSL(@"The App Store didn't return this version."));
		}];
	});
}

static NSDate *BSHTTPDate(NSString *text)
{
	if (![text isKindOfClass:[NSString class]]) return nil;
	static NSDateFormatter *formatter;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		formatter = [NSDateFormatter new];
		formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
		formatter.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
		formatter.dateFormat = @"EEE, dd MMM yyyy HH:mm:ss zzz";
	});
	@synchronized (formatter) { return [formatter dateFromString:text]; }
}

#pragma mark - Uzaktaki IPA'nın Info.plist'i (ipatool get-version-metadata yöntemi)

// Eşzamanlı (arka plan thread'inde) Range isteği. total: dosyanın toplam boyutu (Content-Range'den).
static NSData *BSRangeGET(NSString *url, NSString *range, long long *total, NSInteger *status)
{
	NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:url]];
	[request setValue:[@"bytes=" stringByAppendingString:range] forHTTPHeaderField:@"Range"];
	request.timeoutInterval = 20;
	dispatch_semaphore_t done = dispatch_semaphore_create(0);
	__block NSData *result = nil;
	__block NSHTTPURLResponse *http = nil;
	__block NSError *failure = nil;
	NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
		result = data;
		failure = error;
		http = [response isKindOfClass:[NSHTTPURLResponse class]] ? (NSHTTPURLResponse *)response : nil;
		dispatch_semaphore_signal(done);
	}];
	[task resume];
	if (dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(30 * NSEC_PER_SEC))) != 0) {
		// Zaman aşımı: isteği iptal et ve tamamlanmasını bekle (değişkenler ondan sonra okunur).
		[task cancel];
		dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(5 * NSEC_PER_SEC)));
		if (status) *status = -1;   // -1: zaman aşımı
		return nil;
	}
	if (status) *status = failure ? -2 : http.statusCode;   // -2: bağlantı hatası
	if (http.statusCode != 206) return nil;   // sunucu Range'i desteklemiyorsa tüm dosyayı indirmeyelim
	if (total) {
		NSString *contentRange = nil;
		for (NSString *name in http.allHeaderFields)
			if ([name caseInsensitiveCompare:@"Content-Range"] == NSOrderedSame) contentRange = http.allHeaderFields[name];
		NSRange slash = [contentRange rangeOfString:@"/" options:NSBackwardsSearch];
		*total = slash.location != NSNotFound ? [[contentRange substringFromIndex:NSMaxRange(slash)] longLongValue] : 0;
	}
	return result;
}

// IPA'nın tamamını indirmeden ana uygulamanın Info.plist'ini okur:
// sonundaki zip dizini -> "Payload/X.app/Info.plist" kaydı -> sadece o kayıt indirilip açılır.
// Dönen: version, build, released (Info.plist'teki releaseDate ya da zip'teki dosya tarihi), size.
// Hata olursa nil; problem nedenini söyler.
static NSString *BSFileServerProblem(NSInteger status)
{
	if (status == -1) return BSL(@"Apple's file server didn't answer in time.");
	if (status == -2 || status == 0) return BSL(@"Couldn't connect to Apple's file server.");
	if (status == 403 || status == 404 || status == 410) return BSLF(@"This version's package is no longer on Apple's servers (HTTP %ld).", (long)status);
	if (status == 200) return BSL(@"Apple's file server doesn't allow reading part of the package.");
	return BSLF(@"Apple's file server returned an error (HTTP %ld).", (long)status);
}

+ (NSDictionary *)readRemoteInfoPlist:(NSString *)url versionId:(long long)versionId problem:(NSString **)problem
{
	long long total = 0;
	NSInteger status = 0;
	NSString *unreadable = BSL(@"This version's package couldn't be read.");
	NSData *tail = BSRangeGET(url, @"-262144", &total, &status);
	if ((!tail || total <= 0) && status != -1 && status != -2) {
		// Bazı (eski) paket sunucuları "son N bayt" biçimini desteklemiyor: önce boyutu öğren, sonra açık aralık iste.
		long long probeTotal = 0;
		NSInteger probeStatus = 0;
		if (BSRangeGET(url, @"0-0", &probeTotal, &probeStatus) && probeTotal > 0) {
			long long start = MAX(0LL, probeTotal - 262144);
			tail = BSRangeGET(url, [NSString stringWithFormat:@"%lld-%lld", start, probeTotal - 1], &total, &status);
			[self log:@"sürüm %lld: son kısım açık aralıkla istendi (HTTP %ld)", versionId, (long)status];
		}
	}
	if (!tail || total <= 0) {
		[self log:@"sürüm %lld: IPA sonu okunamadı (HTTP %ld)", versionId, (long)status];
		if (problem) *problem = BSFileServerProblem(status);
		return nil;
	}
	uint64_t cdOffset = 0, cdSize = 0;
	int r = BSRZParseTail(tail.bytes, tail.length, (uint64_t)total, &cdOffset, &cdSize);
	if (r == -2) {
		long long start = MAX(0LL, total - 4194304);
		tail = BSRangeGET(url, [NSString stringWithFormat:@"%lld-%lld", start, total - 1], NULL, &status);
		r = tail ? BSRZParseTail(tail.bytes, tail.length, (uint64_t)total, &cdOffset, &cdSize) : -1;
	}
	if (r != 0) { [self log:@"sürüm %lld: zip dizini bulunamadı (%d)", versionId, r]; if (problem) *problem = unreadable; return nil; }

	uint64_t tailStart = (uint64_t)total - tail.length;
	NSData *cd;
	if (cdOffset >= tailStart) {
		cd = [tail subdataWithRange:NSMakeRange((NSUInteger)(cdOffset - tailStart), (NSUInteger)cdSize)];
	} else {
		if (cdSize == 0 || cdSize > 64ull * 1024 * 1024) { if (problem) *problem = unreadable; return nil; }
		cd = BSRangeGET(url, [NSString stringWithFormat:@"%llu-%llu", cdOffset, cdOffset + cdSize - 1], NULL, &status);
		if (cd.length != cdSize) {
			[self log:@"sürüm %lld: zip dizini indirilemedi (HTTP %ld)", versionId, (long)status];
			if (problem) *problem = cd ? unreadable : BSFileServerProblem(status);
			return nil;
		}
	}

	BSRZEntry entry;
	if (BSRZFindMainInfoPlist(cd.bytes, cd.length, &entry) != 0 || entry.compressedSize > 16 * 1024 * 1024) {
		[self log:@"sürüm %lld: Info.plist bulunamadı", versionId];
		if (problem) *problem = unreadable;
		return nil;
	}
	// Yerel başlık + veri (yerel başlıktaki ad/ek alan uzunluğu bilinmediği için biraz pay bırakılır)
	uint64_t want = 30 + 1024 + entry.compressedSize;
	uint64_t last = MIN(entry.localOffset + want, (uint64_t)total) - 1;
	NSData *chunk = BSRangeGET(url, [NSString stringWithFormat:@"%llu-%llu", entry.localOffset, last], NULL, &status);
	int64_t headerLength = chunk ? BSRZLocalHeaderLength(chunk.bytes, chunk.length) : -1;
	if (headerLength > 0 && (uint64_t)headerLength + entry.compressedSize > chunk.length) {
		last = MIN(entry.localOffset + (uint64_t)headerLength + entry.compressedSize, (uint64_t)total) - 1;
		chunk = BSRangeGET(url, [NSString stringWithFormat:@"%llu-%llu", entry.localOffset, last], NULL, &status);
	}
	if (headerLength < 0 || !chunk || (uint64_t)headerLength + entry.compressedSize > chunk.length) {
		[self log:@"sürüm %lld: Info.plist indirilemedi (HTTP %ld)", versionId, (long)status];
		if (problem) *problem = chunk ? unreadable : BSFileServerProblem(status);
		return nil;
	}
	const uint8_t *raw = (const uint8_t *)chunk.bytes + headerLength;
	NSData *plistData = nil;
	if (entry.method == 0) {
		plistData = [NSData dataWithBytes:raw length:(NSUInteger)entry.compressedSize];
	} else if (entry.method == 8) {
		uint8_t *out = NULL;
		int64_t n = BSZipInflateBuffer(raw, (size_t)entry.compressedSize, entry.size, &out);
		if (n >= 0) plistData = [NSData dataWithBytesNoCopy:out length:(NSUInteger)n freeWhenDone:YES];
	}
	id plist = plistData ? [NSPropertyListSerialization propertyListWithData:plistData options:0 format:NULL error:nil] : nil;
	if (![plist isKindOfClass:[NSDictionary class]]) { [self log:@"sürüm %lld: Info.plist açılamadı", versionId]; if (problem) *problem = unreadable; return nil; }

	NSMutableDictionary *info = [NSMutableDictionary dictionary];
	// Eski uygulamaların çoğunda CFBundleShortVersionString yok: o zaman sürüm numarası CFBundleVersion'dır.
	id version = plist[@"CFBundleShortVersionString"] ?: plist[@"bundleShortVersionString"];
	if (![version description].length) version = plist[@"CFBundleVersion"];
	if ([version description].length) info[@"version"] = [[NSString stringWithFormat:@"%@", version] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
	if (plist[@"CFBundleVersion"]) info[@"build"] = [NSString stringWithFormat:@"%@", plist[@"CFBundleVersion"]];
	// Tarih: Info.plist'te releaseDate varsa o, yoksa zip içindeki Info.plist dosyasının tarihi (ipatool ile aynı)
	NSDate *released = nil;
	id rawDate = plist[@"releaseDate"] ?: plist[@"ReleaseDate"];
	if ([rawDate isKindOfClass:[NSDate class]]) released = rawDate;
	else if ([rawDate isKindOfClass:[NSString class]]) released = [[NSISO8601DateFormatter new] dateFromString:rawDate];
	else if ([rawDate isKindOfClass:[NSNumber class]]) released = [NSDate dateWithTimeIntervalSince1970:[rawDate doubleValue]];
	if (!released && entry.modified > 0) released = [NSDate dateWithTimeIntervalSince1970:(NSTimeInterval)entry.modified];
	if (released) info[@"released"] = released;
	info[@"size"] = @(total);
	info[@"dateSource"] = @"infoplist";
	return info;
}

#pragma mark - Sürüm bilgileri (numara, build, yükleme tarihi, boyut)

static NSString *const kBSVersionInfoKey = @"BSVersionInfo";   // { "appId": { "versionId": {version, build, uploaded, size} } }

+ (NSDictionary *)cachedInfoForAppId:(long long)appId versionId:(long long)versionId
{
	NSDictionary *all = [[NSUserDefaults standardUserDefaults] dictionaryForKey:kBSVersionInfoKey];
	NSDictionary *app = all[[NSString stringWithFormat:@"%lld", appId]];
	id info = [app isKindOfClass:[NSDictionary class]] ? app[[NSString stringWithFormat:@"%lld", versionId]] : nil;
	return [info isKindOfClass:[NSDictionary class]] ? info : nil;
}

+ (void)storeInfo:(NSDictionary *)info appId:(long long)appId versionId:(long long)versionId
{
	NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
	NSMutableDictionary *all = [[defaults dictionaryForKey:kBSVersionInfoKey] mutableCopy] ?: [NSMutableDictionary dictionary];
	NSString *appKey = [NSString stringWithFormat:@"%lld", appId];
	NSMutableDictionary *app = [all[appKey] isKindOfClass:[NSDictionary class]] ? [all[appKey] mutableCopy] : [NSMutableDictionary dictionary];
	app[[NSString stringWithFormat:@"%lld", versionId]] = info;
	all[appKey] = app;
	[defaults setObject:all forKey:kBSVersionInfoKey];
}

// Bekleyen istekler: aynı anda en fazla 2 istek gider, aynı sürüm iki kez sorulmaz.
static NSMutableArray<NSDictionary *> *BSInfoQueue;
static NSMutableDictionary<NSString *, NSMutableArray *> *BSInfoWaiters;
static NSMutableSet<NSString *> *BSInfoFailed;                       // bu oturumda bir daha sorulmayacaklar
static NSMutableDictionary<NSString *, NSString *> *BSInfoProblems;  // bulunamayanların nedeni
static NSInteger BSInfoInFlight;
static const NSInteger kBSMaxInfoRequests = 2;

+ (void)prepareInfoQueue
{
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		BSInfoQueue = [NSMutableArray array];
		BSInfoWaiters = [NSMutableDictionary dictionary];
		BSInfoFailed = [NSMutableSet set];
		BSInfoProblems = [NSMutableDictionary dictionary];
	});
}

+ (void)resolveVersionInfo:(long long)versionId appId:(long long)appId completion:(void (^)(NSDictionary *, NSString *))completion
{
	if (appId <= 0 || versionId <= 0) { completion(nil, BSL(@"Invalid version ID.")); return; }
	[self prepareInfoQueue];
	NSString *key = [NSString stringWithFormat:@"%lld:%lld", appId, versionId];
	NSDictionary *cached = [self cachedInfoForAppId:appId versionId:versionId];
	// Info.plist'ten okunmamış (eski) ya da tarihi eksik kayıtlar bu oturumda bir kez daha sorulur.
	if (cached && (([cached[@"dateSource"] isEqual:@"infoplist"] && cached[@"released"]) || [BSInfoFailed containsObject:key])) { completion(cached, nil); return; }
	if (!cached && [BSInfoFailed containsObject:key]) { completion(nil, BSInfoProblems[key] ?: BSL(@"iTunes didn't return information for this version.")); return; }
	NSMutableArray *waiters = BSInfoWaiters[key];
	if (waiters) { [waiters addObject:[completion copy]]; return; }
	BSInfoWaiters[key] = [NSMutableArray arrayWithObject:[completion copy]];
	// En son istenen önce: kullanıcının şu an baktığı satırlar öne geçer.
	[BSInfoQueue insertObject:@{@"key": key, @"appId": @(appId), @"versionId": @(versionId)} atIndex:0];
	[self pumpInfoQueue];
}

+ (void)forgetFailuresForAppId:(long long)appId
{
	[self prepareInfoQueue];
	NSString *prefix = [NSString stringWithFormat:@"%lld:", appId];
	for (NSString *key in BSInfoFailed.allObjects) if ([key hasPrefix:prefix]) [BSInfoFailed removeObject:key];
	for (NSString *key in BSInfoProblems.allKeys) if ([key hasPrefix:prefix]) [BSInfoProblems removeObjectForKey:key];
}

+ (void)cancelPendingVersionInfo
{
	for (NSDictionary *job in BSInfoQueue) {
		for (void (^cb)(NSDictionary *, NSString *) in BSInfoWaiters[job[@"key"]]) cb(nil, nil);
		[BSInfoWaiters removeObjectForKey:job[@"key"]];
	}
	[BSInfoQueue removeAllObjects];
}

// Geçici sorunlar (bağlantı, zaman aşımı): bu oturumda tekrar denenebilir.
static BOOL BSIsTemporaryProblem(NSString *problem)
{
	return [problem isEqualToString:BSL(@"Apple's file server didn't answer in time.")] ||
	       [problem isEqualToString:BSL(@"Couldn't connect to Apple's file server.")] ||
	       [problem isEqualToString:BSL(@"The App Store service didn't answer in time.")];
}

+ (void)pumpInfoQueue
{
	while (BSInfoInFlight < kBSMaxInfoRequests && BSInfoQueue.count) {
		NSDictionary *job = BSInfoQueue.firstObject;
		[BSInfoQueue removeObjectAtIndex:0];
		BSInfoInFlight++;
		long long appId = [job[@"appId"] longLongValue], versionId = [job[@"versionId"] longLongValue];
		NSString *key = job[@"key"];
		[self fetchItemForAppId:appId versionId:versionId completion:^(NSDictionary *item, NSString *problem) {
			NSDictionary *meta = [item[@"metadata"] isKindOfClass:[NSDictionary class]] ? item[@"metadata"] : nil;
			NSMutableDictionary *info = [NSMutableDictionary dictionary];
			if ([meta[@"bundleShortVersionString"] isKindOfClass:[NSString class]] && [meta[@"bundleShortVersionString"] length]) info[@"version"] = meta[@"bundleShortVersionString"];
			if ([meta[@"bundleVersion"] isKindOfClass:[NSString class]]) info[@"build"] = meta[@"bundleVersion"];
			// Eski sürümlerde kısa sürüm numarası olmayabilir: build numarası sürüm numarası yerine geçer.
			if (!info[@"version"] && [info[@"build"] length]) info[@"version"] = info[@"build"];
			// Metadata'daki sürüm/build sadece yedek: asıl değerler IPA'nın Info.plist'inden gelir.
			NSString *url = [item[@"URL"] isKindOfClass:[NSString class]] ? item[@"URL"] : nil;
			if (!item) {
				[self finishInfo:nil problem:problem ?: BSL(@"iTunes didn't return information for this version.") key:key appId:appId versionId:versionId];
				return;
			}
			if (!url) {
				// Apple kaydı verdi ama indirme adresi yok: genelde 32-bit ya da sunucudan kaldırılmış sürümler.
				[self finishInfo:info.count ? info : nil
				         problem:BSL(@"Apple no longer serves this version (it may be a 32-bit version or removed from Apple's servers).")
				             key:key appId:appId versionId:versionId];
				return;
			}

			// Asıl kaynak IPA'nın kendi Info.plist'i (ipatool gibi): metadata bayat olabiliyor.
			// Okunamazsa yedek olarak paketin Last-Modified tarihi kullanılır.
			dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
				NSString *remoteProblem = nil;
				NSDictionary *remote = [self readRemoteInfoPlist:url versionId:versionId problem:&remoteProblem];
				NSDate *uploaded = nil;
				long long size = 0;
				if (!remote[@"released"]) {
					NSInteger status = 0;
					NSMutableURLRequest *probe = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:url]];
					[probe setValue:@"bytes=0-0" forHTTPHeaderField:@"Range"];
					probe.timeoutInterval = 15;
					dispatch_semaphore_t done = dispatch_semaphore_create(0);
					__block NSHTTPURLResponse *http = nil;
					NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithRequest:probe completionHandler:^(NSData *d, NSURLResponse *response, NSError *e) {
						http = [response isKindOfClass:[NSHTTPURLResponse class]] ? (NSHTTPURLResponse *)response : nil;
						dispatch_semaphore_signal(done);
					}];
					[task resume];
					if (dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(20 * NSEC_PER_SEC))) != 0) {
						[task cancel];
						dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(5 * NSEC_PER_SEC)));
					}
					status = http.statusCode;
					for (NSString *name in http.allHeaderFields) {
						if ([name caseInsensitiveCompare:@"Last-Modified"] == NSOrderedSame) uploaded = BSHTTPDate(http.allHeaderFields[name]);
						if ([name caseInsensitiveCompare:@"Content-Range"] == NSOrderedSame) {
							NSString *range = http.allHeaderFields[name];
							NSRange slash = [range rangeOfString:@"/" options:NSBackwardsSearch];
							if (slash.location != NSNotFound) size = [[range substringFromIndex:NSMaxRange(slash)] longLongValue];
						}
					}
					if (!uploaded) [self log:@"sürüm %lld: tarih yok (HTTP %ld)", versionId, (long)status];
				}
				dispatch_async(dispatch_get_main_queue(), ^{
					if (remote) [info addEntriesFromDictionary:remote];   // Info.plist metadata'dan önceliklidir
					if (uploaded) info[@"uploaded"] = uploaded;
					if (size > 0 && !info[@"size"]) info[@"size"] = @(size);
					[self finishInfo:info problem:remoteProblem key:key appId:appId versionId:versionId];
				});
			});
		}];
	}
}

+ (void)finishInfo:(NSDictionary *)info problem:(NSString *)problem key:(NSString *)key appId:(long long)appId versionId:(long long)versionId
{
	dispatch_async(dispatch_get_main_queue(), ^{
		BSInfoInFlight = MAX(0, BSInfoInFlight - 1);
		// Önceden bilinen alanlar korunur, yeni gelenler üzerine yazılır.
		NSMutableDictionary *merged = [[self cachedInfoForAppId:appId versionId:versionId] mutableCopy] ?: [NSMutableDictionary dictionary];
		if (info) [merged addEntriesFromDictionary:info];
		BOOL useful = merged[@"version"] != nil;
		if (useful) [self storeInfo:merged appId:appId versionId:versionId];
		NSString *reason = useful ? nil : (problem ?: BSL(@"iTunes didn't return information for this version."));
		if (reason) {
			BSInfoProblems[key] = reason;
			[self log:@"sürüm %lld: bilinmiyor: %@", versionId, reason];
		}
		// Bilgi ya da tarih alınamadıysa bu oturumda tekrar sorulmaz; geçici sorunlar hariç.
		BOOL temporary = !useful && BSIsTemporaryProblem(reason);
		if (!temporary && (!useful || !(merged[@"released"] || merged[@"uploaded"]))) [BSInfoFailed addObject:key];
		NSDictionary *result = useful ? merged : nil;
		NSArray *callbacks = BSInfoWaiters[key];
		[BSInfoWaiters removeObjectForKey:key];
		for (void (^cb)(NSDictionary *, NSString *) in callbacks) cb(result, reason);
		[self pumpInfoQueue];
	});
}

#pragma mark - İndirilmiş IPA'dan sürüm bilgisi

+ (void)learnInfoFromIPA:(NSString *)path appId:(long long)appId versionId:(long long)versionId
{
	if (appId <= 0 || versionId <= 0 || path.length == 0) return;
	NSFileHandle *file = [NSFileHandle fileHandleForReadingAtPath:path];
	if (!file) return;
	unsigned long long total = [file seekToEndOfFile];
	unsigned long long tailLength = MIN(total, 4ull * 1024 * 1024);
	[file seekToFileOffset:total - tailLength];
	NSData *tail = [file readDataOfLength:(NSUInteger)tailLength];
	uint64_t cdOffset = 0, cdSize = 0;
	BSRZEntry entry;
	NSData *cd = nil;
	if (BSRZParseTail(tail.bytes, tail.length, total, &cdOffset, &cdSize) == 0 && cdSize < 64ull * 1024 * 1024) {
		[file seekToFileOffset:cdOffset];
		cd = [file readDataOfLength:(NSUInteger)cdSize];
	}
	if (cd.length != cdSize || BSRZFindMainInfoPlist(cd.bytes, cd.length, &entry) != 0 || entry.compressedSize > 16 * 1024 * 1024) {
		[file closeFile];
		[self log:@"sürüm %lld: indirilen IPA'da Info.plist bulunamadı", versionId];
		return;
	}
	[file seekToFileOffset:entry.localOffset];
	NSData *header = [file readDataOfLength:30 + 1024];
	int64_t headerLength = BSRZLocalHeaderLength(header.bytes, header.length);
	NSData *raw = nil;
	if (headerLength > 0) {
		[file seekToFileOffset:entry.localOffset + (uint64_t)headerLength];
		raw = [file readDataOfLength:(NSUInteger)entry.compressedSize];
	}
	[file closeFile];
	NSData *plistData = nil;
	if (raw.length == entry.compressedSize) {
		if (entry.method == 0) plistData = raw;
		else if (entry.method == 8) {
			uint8_t *out = NULL;
			int64_t n = BSZipInflateBuffer(raw.bytes, raw.length, entry.size, &out);
			if (n >= 0) plistData = [NSData dataWithBytesNoCopy:out length:(NSUInteger)n freeWhenDone:YES];
		}
	}
	id plist = plistData ? [NSPropertyListSerialization propertyListWithData:plistData options:0 format:NULL error:nil] : nil;
	if (![plist isKindOfClass:[NSDictionary class]]) { [self log:@"sürüm %lld: indirilen IPA'nın Info.plist'i açılamadı", versionId]; return; }

	NSMutableDictionary *info = [NSMutableDictionary dictionary];
	id version = plist[@"CFBundleShortVersionString"];
	if (![version description].length) version = plist[@"CFBundleVersion"];
	if ([version description].length) info[@"version"] = [[version description] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
	if (plist[@"CFBundleVersion"]) info[@"build"] = [plist[@"CFBundleVersion"] description];
	if (entry.modified > 0) info[@"released"] = [NSDate dateWithTimeIntervalSince1970:(NSTimeInterval)entry.modified];
	info[@"dateSource"] = @"infoplist";
	if (!info[@"version"]) return;
	dispatch_async(dispatch_get_main_queue(), ^{
		NSMutableDictionary *merged = [[self cachedInfoForAppId:appId versionId:versionId] mutableCopy] ?: [NSMutableDictionary dictionary];
		[merged addEntriesFromDictionary:info];
		[self storeInfo:merged appId:appId versionId:versionId];
		[self prepareInfoQueue];
		NSString *key = [NSString stringWithFormat:@"%lld:%lld", appId, versionId];
		[BSInfoProblems removeObjectForKey:key];
		[self log:@"sürüm %lld: bilgi indirilen IPA'dan öğrenildi (%@)", versionId, info[@"version"]];
	});
}

@end
