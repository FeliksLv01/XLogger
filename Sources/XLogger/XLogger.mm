//
//  XLogger.mm
//  XLogger
//
//  Created by FeliksLv on 2025/10/6.
//

#import "include/XLogger/XLogger.h"

#import <TargetConditionals.h>
#import <sys/stat.h>
#import <unistd.h>

#import <mars/xlog/appender.h>
#import <mars/xlog/xlogger.h>
#import <mars/xlog/xloggerbase.h>

#if SWIFT_PACKAGE
#import <ZipArchive.h>
#else
#import <SSZipArchive/SSZipArchive.h>
#endif

#if TARGET_OS_OSX
static NSString *XLoggerAppIdentifier(void) {
    return NSBundle.mainBundle.bundleIdentifier ?: NSProcessInfo.processInfo.processName;
}
#endif

@implementation MarsXLoggerConfig

- (instancetype)init {
    self = [super init];
    if (self) {
        _cacheDays = 7;
        _pubKey = @"";
        _compressMode = MarsXLoggerCompressModeZlib;
        _compressLevel = 6;
    }
    return self;
}

@end

@interface MarsXLoggerDefaultFormatter: NSObject <DDLogFormatter>

@property (nonatomic, strong) NSDateFormatter *dateFormatter;

@end

@implementation MarsXLoggerDefaultFormatter

- (instancetype)init
{
    self = [super init];
    if (self) {
        
    }
    return self;
}

- (NSString *)formatLogMessage:(DDLogMessage *)logMessage {
    NSDate *timestamp = logMessage.timestamp ?: [NSDate date];
    NSString *fileName = [logMessage.fileName lastPathComponent];
    NSUInteger lineNumber = logMessage.line;
    NSString *functionName = logMessage.function ?: @"";
    NSString *flagName;
    switch (logMessage.flag) {
        case DDLogFlagError:
            flagName = @"Error";
            break;
        case DDLogFlagWarning:
            flagName = @"Warning";
            break;
        case DDLogFlagInfo:
            flagName = @"Info";
            break;
        case DDLogFlagDebug:
            flagName = @"Debug";
            break;
        case DDLogFlagVerbose:
            flagName = @"Verbose";
            break;
        default:
            flagName = @"Unknown";
            break;
    }
    
    return [NSString stringWithFormat:@"[%@] [%@] %@:%lu %@: %@",
            [self.dateFormatter stringFromDate:timestamp],
            flagName,
            fileName,
            (unsigned long)lineNumber,
            functionName,
            logMessage.message];
}

- (NSDateFormatter *)dateFormatter {
    if (!_dateFormatter) {
        _dateFormatter = [[NSDateFormatter alloc] init];
        [_dateFormatter setDateFormat:@"yyyy-MM-dd HH:mm:ss.SSS"];
    }
    return _dateFormatter;
}

@end

@interface MarsXLogger ()
@property (nonatomic, copy) NSString *logDir;
@property (nonatomic, copy) NSString *namePrefix;
@property (nonatomic) uint64_t diskQuota;
@property (nonatomic, strong) dispatch_source_t quotaTimer;
@property (nonatomic) MarsXLoggerDefaultFormatter *defaultFormatter;
@end

@implementation MarsXLogger

+ (MarsXLogger *)shared {
    static MarsXLogger *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[MarsXLogger alloc] init];
    });
    return instance;
}

- (void)setupXLog:(MarsXLoggerConfig *)config {
    // Mars ignores a second open. Keep cleanup scoped to the original session too.
    if (self.namePrefix) return;
    self.namePrefix = config.namePrefix ?: @"xlog";
    self.diskQuota = config.logFilesDiskQuota;
    mars::xlog::XLogConfig xlogConfig;
    xlogConfig.mode_ = mars::xlog::kAppenderAsync;
#if TARGET_OS_OSX
    NSString *library = NSSearchPathForDirectoriesInDomains(NSLibraryDirectory, NSUserDomainMask, YES).firstObject;
    NSString *baseDir = [[library stringByAppendingPathComponent:@"Logs"] stringByAppendingPathComponent:XLoggerAppIdentifier()];
#else
    NSString *baseDir = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
#endif
    NSString *logPath = [baseDir stringByAppendingPathComponent:config.logDir];
    self.logDir = logPath;
    
    xlogConfig.logdir_ = [logPath UTF8String];
    xlogConfig.nameprefix_ = self.namePrefix.UTF8String;
    xlogConfig.pub_key_ = [config.pubKey UTF8String];
    xlogConfig.compress_mode_ = (mars::xlog::TCompressMode)config.compressMode;
    xlogConfig.compress_level_ = (int)config.compressLevel;
    xlogConfig.cachedir_ = "";
    xlogConfig.cache_days_ = (unsigned int)config.cacheDays;
    
#if DEBUG
    xlogger_SetLevel((TLogLevel)kLevelDebug);
#else
    
    xlogger_SetLevel((TLogLevel)kLevelInfo);
#endif
    
    uint64_t threshold = config.maximumFileSize;
    if (self.diskQuota && (!threshold || threshold > self.diskQuota)) {
        threshold = self.diskQuota;
    }
    // Set before open so even startup writes use the new threshold.
    mars::xlog::appender_set_max_file_size(threshold);
    mars::xlog::appender_open(xlogConfig);
    if (self.diskQuota) {
        [self trimLogFiles];
        // Mars drains its own buffer independently of DDLog.flushLog().
        self.quotaTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, self.loggerQueue);
        dispatch_source_set_timer(self.quotaTimer, dispatch_time(DISPATCH_TIME_NOW, 30 * NSEC_PER_SEC),
                                  30 * NSEC_PER_SEC, NSEC_PER_SEC);
        __weak MarsXLogger *weakLogger = self;
        dispatch_source_set_event_handler(self.quotaTimer, ^{
            [weakLogger trimLogFiles];
        });
        dispatch_resume(self.quotaTimer);
    }
}

- (void)trimLogFiles {
    @synchronized (self) {
        if (!self.diskQuota) return;
        NSString *prefix = [self.namePrefix stringByAppendingString:@"_"];
        NSFileManager *manager = NSFileManager.defaultManager;
        NSMutableDictionary<NSString *, NSNumber *> *sizes = [NSMutableDictionary dictionary];
        uint64_t total = 0;
        for (NSString *name in [manager contentsOfDirectoryAtPath:self.logDir error:nil]) {
            if (![name hasPrefix:prefix]) continue;
            NSString *suffix = [name substringFromIndex:prefix.length];
            if ([suffix rangeOfString:@"^[0-9]{8}(_[1-9][0-9]*)?[.]xlog\\z"
                              options:NSRegularExpressionSearch].location == NSNotFound) continue;
            NSString *path = [self.logDir stringByAppendingPathComponent:name];
            struct stat info;
            if (lstat(path.fileSystemRepresentation, &info) != 0 || !S_ISREG(info.st_mode)) continue;
            sizes[name] = @(info.st_size);
            total += info.st_size;
        }
        if (total <= self.diskQuota) return;

        // Mars names volumes prefix_YYYYMMDD[_N].xlog. Compare 2 before 10.
        NSArray<NSString *> *names = [sizes.allKeys sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
            return [a.stringByDeletingPathExtension compare:b.stringByDeletingPathExtension options:NSNumericSearch];
        }];
        for (NSUInteger i = 0; i + 1 < names.count && total > self.diskQuota; ++i) {
            NSString *name = names[i];
            NSString *path = [self.logDir stringByAppendingPathComponent:name];
            if (unlink(path.fileSystemRepresentation) == 0) total -= sizes[name].unsignedLongLongValue;
        }
    }
}

- (nullable NSURL *)getLogPath {
    if (self.logDir) {
        return [NSURL fileURLWithPath:self.logDir];
    }
    return nil;
}

- (void)flush {
    mars::xlog::appender_flush_sync();
    [self trimLogFiles];
}

- (void)close {
    @synchronized (self) {
        if (self.quotaTimer) {
            dispatch_source_cancel(self.quotaTimer);
            self.quotaTimer = nil;
        }
        mars::xlog::appender_close();
        [self trimLogFiles];
        self.diskQuota = 0;
        self.namePrefix = nil;
    }
}

- (void)logMessage:(DDLogMessage *)logMessage {
    TLogLevel level;
    switch (logMessage.level) {
        case DDLogLevelVerbose:
            level = kLevelVerbose;
            break;
        case DDLogLevelDebug:
            level = kLevelDebug;
            break;
        case DDLogLevelInfo:
            level = kLevelInfo;
            break;
        case DDLogLevelWarning:
            level = kLevelWarn;
            break;
        case DDLogLevelError:
            level = kLevelError;
            break;
        default:
            level = kLevelInfo;
            break;
    }
    
    const char *filename = logMessage.file ? [logMessage.file.lastPathComponent UTF8String] : "";
    const char *funcname = [logMessage.function UTF8String] ?: "";
    
    XLoggerInfo info = {};
    gettimeofday(&info.timeval, nullptr);
    info.pid = info.tid = info.maintid = -1;
    info.level = level;
    info.line = (int)logMessage.line;
    info.filename = filename;
    info.func_name = funcname;
    info.tag = "";
    
    id <DDLogFormatter> logFormatter = _logFormatter;
    if (_logFormatter == nil) {
        logFormatter = self.defaultFormatter;
    }
    
    const char *message = [[logFormatter formatLogMessage:logMessage] UTF8String];
    xlogger_Write(&info, message);
}

- (nullable NSURL *)zipLogs:(NSError **)error {
    NSURL *pathURL = [self getLogPath];
    if (!pathURL) {
        return nil;
    }
    
    NSString *path = [pathURL path];
    
    BOOL isDirectory = YES;
    NSFileManager *fileManager = [NSFileManager defaultManager];
    
    if (![fileManager fileExistsAtPath:path isDirectory:&isDirectory] || !isDirectory) {
        return nil;
    }
    // 目标目录：Caches/xlog，生成压缩包前清空该目录
    NSString *cacheDir = [NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES) objectAtIndex:0];
#if TARGET_OS_OSX
    cacheDir = [cacheDir stringByAppendingPathComponent:XLoggerAppIdentifier()];
#endif
    NSString *zipDir = [cacheDir stringByAppendingPathComponent:@"xlog"];

    if ([fileManager fileExistsAtPath:zipDir]) {
        if (![fileManager removeItemAtPath:zipDir error:error]) {
            return nil;
        }
    }
    if (![fileManager createDirectoryAtPath:zipDir withIntermediateDirectories:YES attributes:nil error:error]) {
        return nil;
    }

    NSString *bundleIdentifier = [[NSBundle mainBundle] bundleIdentifier] ?: @"";
    long long timestamp = (long long)[[NSDate date] timeIntervalSince1970];
    NSString *zipFileName = [NSString stringWithFormat:@"%@_log_%lld.zip", bundleIdentifier, timestamp];
    NSString *zipFilePath = [zipDir stringByAppendingPathComponent:zipFileName];

    BOOL success = [SSZipArchive createZipFileAtPath:zipFilePath withContentsOfDirectory:path];
    if (success) {
        return [NSURL fileURLWithPath:zipFilePath];
    } else {
        if (error) {
            *error = [NSError errorWithDomain:@"LogZipError"
                                         code:-1
                                     userInfo:@{NSLocalizedDescriptionKey: @"Failed to create zip file"}];
        }
        return nil;
    }
}

- (void)zipLogsWithCompletion:(void (^)(NSURL *_Nullable, NSError *_Nullable))completion {
    __weak __typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSError *error = nil;
        NSURL *resultURL = [weakSelf zipLogs:&error];
        
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) {
                completion(resultURL, error);
            }
        });
    });
}

- (MarsXLoggerDefaultFormatter *)defaultFormatter {
    if (!_defaultFormatter) {
        _defaultFormatter = [[MarsXLoggerDefaultFormatter alloc] init];
    }
    return _defaultFormatter;
}

@end
