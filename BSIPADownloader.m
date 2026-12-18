#import "BSIPADownloader.h"
#import "BSiTunesVersions.h"
#import "BSIPAExport.h"
#import "BSZipReader.h"
#import "BSZipAppend.h"
#import "BSLocalization.h"
#import <UIKit/UIKit.h>

// StoreServices (gizli): cihazda App Store'a giriş yapmış hesap
@interface SSAccountStore : NSObject
+ (instancetype)defaultStore;
- (id)activeAccount;
@end

@interface BSIPADownloader () <NSURLSessionDownloadDelegate>
@property (nonatomic, strong) NSURLSession *session;
@property (nonatomic, strong) NSURLSessionDownloadTask *task;
@property (nonatomic, strong) NSDictionary *item;
@property (nonatomic, copy) NSString *fileName;
@property (nonatomic, copy) NSString *downloadedPath;
@property (nonatomic, copy) void (^statusBlock)(NSString *);
@property (nonatomic, copy) void (^progressBlock)(long long, long long);
@property (nonatomic, copy) void (^completionBlock)(NSString *, NSString *);
@property (nonatomic) BOOL cancelled;
@property (nonatomic) BOOL checkedSpace;
@property (nonatomic) long long versionId;
@property (nonatomic) long long appId;
@end

@implementation BSIPADownloader

static BSIPADownloader *BSCurrentDownload;

+ (BOOL)isDownloading
{
	return BSCurrentDownload != nil;
}

+ (void)cancel
{
	BSIPADownloader *d = BSCurrentDownload;
	if (!d) return;
	d.cancelled = YES;
	[d.task cancel];
	[d.session invalidateAndCancel];   // oturum delegeyi tutar; iptalde de bırakılsın
	[BSiTunesVersions log:@"IPA: indirme iptal edildi"];
	[d finishWithPath:nil error:BSL(@"The download was cancelled.")];
}

// Dosya adında sadece harf, rakam, boşluk ve ._- kalsın
static NSString *BSSafeFileName(NSString *text)
{
	NSMutableString *out = [NSMutableString string];
	NSCharacterSet *allowed = [NSCharacterSet alphanumericCharacterSet];
	for (NSUInteger i = 0; i < text.length; i++) {
		unichar c = [text characterAtIndex:i];
		if ([allowed characterIsMember:c] || c == ' ' || c == '.' || c == '_' || c == '-') [out appendFormat:@"%C", c];
	}
	NSString *trimmed = [out stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
	return trimmed.length ? trimmed : @"App";
}

+ (void)downloadAppId:(long long)appId versionId:(long long)versionId name:(NSString *)name version:(NSString *)version
               status:(void (^)(NSString *))status progress:(void (^)(long long, long long))progress
           completion:(void (^)(NSString *, NSString *))completion
{
	if (BSCurrentDownload) { completion(nil, BSL(@"Another IPA download is in progress.")); return; }
	BSIPADownloader *d = [BSIPADownloader new];
	d.statusBlock = status;
	d.progressBlock = progress;
	d.completionBlock = completion;
	BSCurrentDownload = d;
	d.versionId = versionId;
	d.appId = appId;
	[UIApplication sharedApplication].idleTimerDisabled = YES;   // ekran kapanıp indirme durmasın
	[BSiTunesVersions log:@"--- IPA indirme: uygulama %lld, sürüm %lld", appId, versionId];

	status(BSL(@"Asking iTunes for the download…"));
	[BSiTunesVersions fetchItemForAppId:appId versionId:versionId completion:^(NSDictionary *item, NSString *errorMessage) {
		if (d.cancelled) return;
		NSString *url = [item[@"URL"] isKindOfClass:[NSString class]] ? item[@"URL"] : nil;
		if (!url) {
			NSString *problem = errorMessage ?: (item ? BSL(@"Apple no longer serves this version (it may be a 32-bit version or removed from Apple's servers).")
			                                          : BSL(@"iTunes didn't return a download address."));
			[BSiTunesVersions log:@"IPA: indirme adresi alınamadı: %@", problem];
			[d finishWithPath:nil error:problem];
			return;
		}
		NSDictionary *meta = [item[@"metadata"] isKindOfClass:[NSDictionary class]] ? item[@"metadata"] : @{};
		NSString *appName = name.length ? name : ([meta[@"itemName"] isKindOfClass:[NSString class]] ? meta[@"itemName"] : @"App");
		NSString *appVersion = version.length ? version : ([meta[@"bundleShortVersionString"] isKindOfClass:[NSString class]] ? meta[@"bundleShortVersionString"] : [NSString stringWithFormat:@"%lld", versionId]);
		d.item = item;
		d.fileName = [NSString stringWithFormat:@"%@_%@.ipa", BSSafeFileName(appName), BSSafeFileName(appVersion)];

		d.statusBlock(BSL(@"Downloading the IPA…"));
		NSURLSessionConfiguration *config = [NSURLSessionConfiguration defaultSessionConfiguration];
		config.timeoutIntervalForRequest = 60;
		d.session = [NSURLSession sessionWithConfiguration:config delegate:d delegateQueue:[NSOperationQueue mainQueue]];
		d.task = [d.session downloadTaskWithURL:[NSURL URLWithString:url]];
		[d.task resume];
	}];
}

#pragma mark - İndirme

// Cihazda kalan boş alan (bayt); bilinmiyorsa -1
static long long BSFreeSpace(void)
{
	NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfFileSystemForPath:NSHomeDirectory() error:nil];
	return attrs[NSFileSystemFreeSize] ? [attrs[NSFileSystemFreeSize] longLongValue] : -1;
}

- (void)URLSession:(NSURLSession *)session downloadTask:(NSURLSessionDownloadTask *)downloadTask
      didWriteData:(int64_t)bytesWritten totalBytesWritten:(int64_t)totalBytesWritten totalBytesExpectedToWrite:(int64_t)totalBytesExpectedToWrite
{
	// Boyut ilk kez belli olunca yer var mı bak: IPA'nın kendisi + sonradan eklenenler için pay.
	if (!self.checkedSpace && totalBytesExpectedToWrite > 0) {
		self.checkedSpace = YES;
		long long available = BSFreeSpace();
		[BSiTunesVersions log:@"IPA: boyut %lld bayt, boş alan %lld bayt", (long long)totalBytesExpectedToWrite, available];
		if (available >= 0 && available < totalBytesExpectedToWrite + 50 * 1024 * 1024) {
			NSString *need = [NSByteCountFormatter stringFromByteCount:totalBytesExpectedToWrite countStyle:NSByteCountFormatterCountStyleFile];
			self.cancelled = YES;
			[downloadTask cancel];
			[session invalidateAndCancel];
			[self finishWithPath:nil error:BSLF(@"Not enough storage: the IPA needs %@. Free up some space and try again.", need)];
			return;
		}
	}
	if (self.progressBlock) self.progressBlock(totalBytesWritten, totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : 0);
}

- (void)URLSession:(NSURLSession *)session downloadTask:(NSURLSessionDownloadTask *)downloadTask didFinishDownloadingToURL:(NSURL *)location
{
	// Geçici dosya bu metod bitince silinir: hemen kalıcı bir yere taşı.
	NSInteger status = [downloadTask.response isKindOfClass:[NSHTTPURLResponse class]] ? ((NSHTTPURLResponse *)downloadTask.response).statusCode : 200;
	if (status != 200) { [BSiTunesVersions log:@"IPA: sunucu HTTP %ld döndürdü", (long)status]; self.downloadedPath = nil; return; }
	NSString *partial = [[BSIPAExport exportsDirectory] stringByAppendingPathComponent:@".partial"];
	[[NSFileManager defaultManager] createDirectoryAtPath:partial withIntermediateDirectories:YES attributes:nil error:nil];
	NSString *dest = [partial stringByAppendingPathComponent:self.fileName];
	[[NSFileManager defaultManager] removeItemAtPath:dest error:nil];
	NSError *error = nil;
	if ([[NSFileManager defaultManager] moveItemAtPath:location.path toPath:dest error:&error]) self.downloadedPath = dest;
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error
{
	[session finishTasksAndInvalidate];
	if (self.cancelled) return;
	if (error) {
		[BSiTunesVersions log:@"IPA: indirme hatası %@ (%ld) %@", error.domain, (long)error.code, error.localizedDescription];
		[self finishWithPath:nil error:error.localizedDescription];
		return;
	}
	if (!self.downloadedPath) {
		NSInteger status = [task.response isKindOfClass:[NSHTTPURLResponse class]] ? ((NSHTTPURLResponse *)task.response).statusCode : 0;
		[self finishWithPath:nil error:BSLF(@"The download failed (HTTP %ld).", (long)status)];
		return;
	}
	self.statusBlock(BSL(@"Adding DRM info and metadata…"));
	NSString *path = self.downloadedPath;
	NSDictionary *item = self.item;
	NSString *fileName = self.fileName;
	long long appId = self.appId, versionId = self.versionId;
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
		NSString *problem = [BSIPADownloader patchIPA:path item:item];
		if (problem) [BSiTunesVersions log:@"IPA: tamamlanamadı: %@", problem];
		NSString *finalPath = nil;
		if (!problem) {
			// Aynı adda dosya varsa sonuna sayı ekle
			NSString *dir = [BSIPAExport exportsDirectory];
			NSString *base = fileName.stringByDeletingPathExtension;
			finalPath = [dir stringByAppendingPathComponent:fileName];
			for (int n = 2; [[NSFileManager defaultManager] fileExistsAtPath:finalPath]; n++)
				finalPath = [dir stringByAppendingPathComponent:[NSString stringWithFormat:@"%@ (%d).ipa", base, n]];
			NSError *moveError = nil;
			if (![[NSFileManager defaultManager] moveItemAtPath:path toPath:finalPath error:&moveError]) {
				problem = moveError.localizedDescription;
				finalPath = nil;
				[BSiTunesVersions log:@"IPA: kütüphaneye taşınamadı: %@", problem];
			} else {
				[BSiTunesVersions log:@"IPA: hazır: %@", finalPath.lastPathComponent];
				// Sürüm listesinde bilinmeyen kalan sürümler için: bilgiyi indirilen paketten öğren.
				if (versionId > 0) [BSiTunesVersions learnInfoFromIPA:finalPath appId:appId versionId:versionId];
			}
		}
		if (problem) [[NSFileManager defaultManager] removeItemAtPath:path error:nil];
		dispatch_async(dispatch_get_main_queue(), ^{ [self finishWithPath:finalPath error:problem]; });
	});
}

#pragma mark - IPA'yı tamamlama

// İndirilen paketin içine sinf dosyalarını ve iTunesMetadata.plist'i ekler. Hata yoksa nil döner.
+ (NSString *)patchIPA:(NSString *)path item:(NSDictionary *)item
{
	BSZipArchive *zip = BSZipOpen(path.fileSystemRepresentation);
	if (!zip) return BSL(@"The downloaded file isn't a valid IPA.");

	// Uygulama klasörü: "Payload/Foo.app/"
	NSString *appDir = nil;
	for (size_t i = 0; i < BSZipCount(zip) && !appDir; i++) {
		NSString *entryName = [NSString stringWithUTF8String:BSZipEntryAt(zip, i)->name ?: ""];
		NSRange r = [entryName rangeOfString:@".app/"];
		if ([entryName hasPrefix:@"Payload/"] && r.location != NSNotFound) appDir = [entryName substringToIndex:NSMaxRange(r)];
	}
	if (!appDir) { BSZipClose(zip); return BSL(@"The downloaded file isn't a valid IPA."); }

	NSDictionary *(^readPlist)(NSString *) = ^NSDictionary *(NSString *entryName) {
		const BSZipEntry *e = BSZipFind(zip, entryName.UTF8String);
		uint8_t *buffer = NULL;
		int64_t len = e ? BSZipRead(zip, e, 4 << 20, &buffer) : -1;
		if (len <= 0) { free(buffer); return nil; }
		NSData *data = [NSData dataWithBytesNoCopy:buffer length:(NSUInteger)len freeWhenDone:YES];
		id plist = [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:nil];
		return [plist isKindOfClass:[NSDictionary class]] ? plist : nil;
	};
	NSDictionary *manifest = readPlist([appDir stringByAppendingString:@"SC_Info/Manifest.plist"]);
	NSDictionary *info = readPlist([appDir stringByAppendingString:@"Info.plist"]);
	BSZipClose(zip);

	// DRM dosyaları: Manifest.plist varsa SinfPaths sırasıyla, yoksa SC_Info/<çalıştırılabilir>.sinf
	NSMutableArray<NSData *> *sinfs = [NSMutableArray array];
	for (NSDictionary *s in ([item[@"sinfs"] isKindOfClass:[NSArray class]] ? item[@"sinfs"] : @[])) {
		if ([s isKindOfClass:[NSDictionary class]] && [s[@"sinf"] isKindOfClass:[NSData class]]) [sinfs addObject:s[@"sinf"]];
	}
	if (sinfs.count == 0) return BSL(@"iTunes didn't return the DRM info (sinf) for this version.");

	NSMutableArray<NSString *> *names = [NSMutableArray array];
	NSMutableArray<NSData *> *datas = [NSMutableArray array];
	NSArray *sinfPaths = [manifest[@"SinfPaths"] isKindOfClass:[NSArray class]] ? manifest[@"SinfPaths"] : nil;
	if (sinfPaths.count) {
		for (NSUInteger i = 0; i < sinfPaths.count && i < sinfs.count; i++) {
			if (![sinfPaths[i] isKindOfClass:[NSString class]]) continue;
			[names addObject:[appDir stringByAppendingString:sinfPaths[i]]];
			[datas addObject:sinfs[i]];
		}
	} else {
		NSString *executable = [info[@"CFBundleExecutable"] isKindOfClass:[NSString class]] ? info[@"CFBundleExecutable"] : nil;
		if (!executable) return BSL(@"The app's Info.plist couldn't be read.");
		[names addObject:[NSString stringWithFormat:@"%@SC_Info/%@.sinf", appDir, executable]];
		[datas addObject:sinfs[0]];
	}

	// iTunesMetadata.plist: Apple'ın verdiği bilgiler (+ hesap adı, biliniyorsa)
	NSMutableDictionary *metadata = [([item[@"metadata"] isKindOfClass:[NSDictionary class]] ? item[@"metadata"] : @{}) mutableCopy];
	Class storeClass = NSClassFromString(@"SSAccountStore");
	id account = [storeClass respondsToSelector:@selector(defaultStore)] ? [[storeClass defaultStore] activeAccount] : nil;
	NSString *accountName = [account respondsToSelector:@selector(accountName)] ? [account valueForKey:@"accountName"] : nil;
	if ([accountName isKindOfClass:[NSString class]] && accountName.length) {
		metadata[@"apple-id"] = accountName;
		metadata[@"userName"] = accountName;
	}
	NSData *metaData = [NSPropertyListSerialization dataWithPropertyList:metadata format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
	if (metaData) { [names addObject:@"iTunesMetadata.plist"]; [datas addObject:metaData]; }

	BSZipNewFile *files = calloc(names.count, sizeof(BSZipNewFile));
	for (NSUInteger i = 0; i < names.count; i++) {
		files[i].name = names[i].UTF8String;
		files[i].data = datas[i].bytes;
		files[i].size = datas[i].length;
	}
	char err[160] = {0};
	int result = BSZipAppendFiles(path.fileSystemRepresentation, files, names.count, err, sizeof(err));
	free(files);
	if (result != 0) return BSLF(@"Couldn't finish the IPA: %@", [NSString stringWithUTF8String:err]);
	return nil;
}

#pragma mark - Bitiş

- (void)finishWithPath:(NSString *)path error:(NSString *)error
{
	if (BSCurrentDownload != self) return;
	BSCurrentDownload = nil;
	[UIApplication sharedApplication].idleTimerDisabled = NO;
	if (!path && self.downloadedPath) [[NSFileManager defaultManager] removeItemAtPath:self.downloadedPath error:nil];
	void (^completion)(NSString *, NSString *) = self.completionBlock;
	self.statusBlock = nil;
	self.progressBlock = nil;
	self.completionBlock = nil;
	if (completion) completion(path, error);
}

@end
