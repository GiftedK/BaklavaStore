#import "BSIPAExport.h"
#import "BSLocalization.h"
#import "BSPrivate.h"
#import "BSZip.h"
#import "BSMachO.h"

static NSString *const kBSExportsDir = @"/var/mobile/Documents/BaklavaStore/IPAs";

static void BSMain(void (^block)(void))
{
	if ([NSThread isMainThread]) block();
	else dispatch_async(dispatch_get_main_queue(), block);
}

#pragma mark -

@implementation BSIPAExport

+ (NSString *)exportsDirectory
{
	return kBSExportsDir;
}

+ (BSEncryptionState)encryptionStateOfExecutable:(NSString *)path
{
	BSMachOInfo info = BSMachOInspectFile(path.fileSystemRepresentation);
	if (!info.valid || info.encrypted < 0) return BSEncryptionUnknown;
	return info.encrypted ? BSEncryptionFairPlay : BSEncryptionNone;
}

+ (unsigned long long)sizeOfPath:(NSString *)path
{
	unsigned long long total = 0;
	NSDirectoryEnumerator *e = [[NSFileManager defaultManager] enumeratorAtPath:path];
	for (NSString *rel in e) {
		(void)rel;
		NSDictionary *attrs = e.fileAttributes;
		if ([attrs[NSFileType] isEqualToString:NSFileTypeRegular]) total += [attrs[NSFileSize] unsignedLongLongValue];
	}
	return total;
}

+ (NSString *)safeFileName:(NSString *)s
{
	// Harf (her dilden), rakam, boşluk ve . _ - dışındaki karakterleri at
	NSMutableCharacterSet *ok = [NSMutableCharacterSet alphanumericCharacterSet];
	[ok addCharactersInString:@" ._-"];
	NSString *clean = [[s componentsSeparatedByCharactersInSet:ok.invertedSet] componentsJoinedByString:@""];
	clean = [clean stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
	return clean.length ? clean : @"App";
}

// iTunesMetadata.plist içinden kişisel bilgileri siler
+ (NSData *)strippedMetadata:(NSData *)data
{
	NSPropertyListFormat format = NSPropertyListXMLFormat_v1_0;
	id plist = [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListMutableContainersAndLeaves format:&format error:nil];
	if (![plist isKindOfClass:[NSMutableDictionary class]]) return nil;
	NSMutableDictionary *dict = plist;
	for (NSString *key in @[@"apple-id", @"appleId", @"AppleID", @"userName", @"UserName", @"purchaserID",
	                        @"downloaderID", @"DSPersonID", @"altDSID", @"AltDSID", @"FirstName", @"LastName"]) {
		[dict removeObjectForKey:key];
	}
	id downloadInfo = dict[@"com.apple.iTunesStore.downloadInfo"];
	if ([downloadInfo isKindOfClass:[NSMutableDictionary class]]) {
		[(NSMutableDictionary *)downloadInfo removeObjectForKey:@"accountInfo"];
	}
	return [NSPropertyListSerialization dataWithPropertyList:dict format:format options:0 error:nil];
}

+ (void)exportBundleId:(NSString *)bundleId
     stripPersonalInfo:(BOOL)stripPersonalInfo
              progress:(void (^)(double))progress
            completion:(void (^)(NSURL *, unsigned long long, BSEncryptionState, NSString *))completion
{
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
		void (^fail)(NSString *) = ^(NSString *msg) {
			BSMain(^{ completion(nil, 0, BSEncryptionUnknown, msg); });
		};

		Class cls = NSClassFromString(@"LSApplicationProxy");
		LSApplicationProxy *proxy = [cls respondsToSelector:@selector(applicationProxyForIdentifier:)] ? [cls applicationProxyForIdentifier:bundleId] : nil;
		NSString *appPath = [proxy respondsToSelector:@selector(bundleURL)] ? proxy.bundleURL.path : nil;
		NSFileManager *fm = [NSFileManager defaultManager];
		BOOL isDir = NO;
		if (appPath.length == 0 || ![fm fileExistsAtPath:appPath isDirectory:&isDir] || !isDir) {
			fail(BSL(@"The app bundle wasn't found."));
			return;
		}

		NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:[appPath stringByAppendingPathComponent:@"Info.plist"]];
		NSString *executable = [info[@"CFBundleExecutable"] isKindOfClass:[NSString class]] ? info[@"CFBundleExecutable"] : nil;
		if (!info || executable.length == 0) {
			fail(BSL(@"Couldn't read the app bundle. BaklavaStore may not have the required permissions."));
			return;
		}
		BSEncryptionState encryption = [self encryptionStateOfExecutable:[appPath stringByAppendingPathComponent:executable]];

		// Yer kontrolü (IPA sıkıştırmasız olduğu için uygulama boyutu kadar yer gerekir)
		unsigned long long total = [self sizeOfPath:appPath];
		[fm createDirectoryAtPath:kBSExportsDir withIntermediateDirectories:YES attributes:nil error:nil];
		NSDictionary *fsAttrs = [fm attributesOfFileSystemForPath:kBSExportsDir error:nil];
		unsigned long long freeSpace = [fsAttrs[NSFileSystemFreeSize] unsignedLongLongValue];
		if (fsAttrs && freeSpace < total + 100ull * 1024 * 1024) {
			NSString *need = [NSByteCountFormatter stringFromByteCount:(long long)total countStyle:NSByteCountFormatterCountStyleFile];
			NSString *have = [NSByteCountFormatter stringFromByteCount:(long long)freeSpace countStyle:NSByteCountFormatterCountStyleFile];
			fail([NSString stringWithFormat:BSL(@"Not enough free space. Needed: about %@, free: %@."), need, have]);
			return;
		}

		// Dosya adı: Ad_sürüm.ipa
		NSString *name = proxy.localizedName ?: bundleId;
		NSString *version = [proxy respondsToSelector:@selector(shortVersionString)] ? proxy.shortVersionString : nil;
		NSString *base = [self safeFileName:name];
		if (version.length) base = [base stringByAppendingFormat:@"_%@", [self safeFileName:version]];
		NSString *ipaPath = [kBSExportsDir stringByAppendingPathComponent:[base stringByAppendingString:@".ipa"]];
		NSString *partPath = [ipaPath stringByAppendingString:@".part"];

		NSString *error = nil;
		BSZipWriter *w = [[BSZipWriter alloc] initWithPath:partPath error:&error];
		if (!w) { fail(error); return; }
		w.totalBytes = total;
		if (progress) {
			w.progressHandler = ^(unsigned long long done, unsigned long long all) {
				double fraction = all ? (double)done / (double)all : 0;
				BSMain(^{ progress(MIN(1.0, fraction)); });
			};
		}

		// Payload/<Uygulama>.app
		NSString *zipAppName = [@"Payload" stringByAppendingPathComponent:appPath.lastPathComponent];
		if (![w addDirectory:appPath as:zipAppName error:&error]) {
			[w cancel];
			fail([NSString stringWithFormat:BSL(@"Couldn't create IPA: %@"), error]);
			return;
		}

		// iTunesMetadata.plist (App Store uygulamalarında .app'in bir üst klasöründe durur)
		NSString *metaPath = [appPath.stringByDeletingLastPathComponent stringByAppendingPathComponent:@"iTunesMetadata.plist"];
		NSData *meta = [NSData dataWithContentsOfFile:metaPath];
		if (meta) {
			NSData *toWrite = stripPersonalInfo ? [self strippedMetadata:meta] : meta;
			// Temizlenemezse kişisel bilgi sızmasın diye hiç eklenmez
			if (toWrite && ![w addData:toWrite as:@"iTunesMetadata.plist" error:&error]) {
				[w cancel];
				fail([NSString stringWithFormat:BSL(@"Couldn't create IPA: %@"), error]);
				return;
			}
		}

		if (![w finish:&error]) {
			fail([NSString stringWithFormat:BSL(@"Couldn't create IPA: %@"), error]);
			return;
		}

		[fm removeItemAtPath:ipaPath error:nil];
		NSError *moveErr = nil;
		if (![fm moveItemAtPath:partPath toPath:ipaPath error:&moveErr]) {
			[fm removeItemAtPath:partPath error:nil];
			fail([NSString stringWithFormat:BSL(@"Couldn't save IPA: %@"), moveErr.localizedDescription]);
			return;
		}
		unsigned long long size = [[fm attributesOfItemAtPath:ipaPath error:nil][NSFileSize] unsignedLongLongValue];
		BSMain(^{ completion([NSURL fileURLWithPath:ipaPath], size, encryption, nil); });
	});
}

@end
