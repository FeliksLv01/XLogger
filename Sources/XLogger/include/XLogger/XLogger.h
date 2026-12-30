//
//  XLogger.h
//  XLogger
//
//  Created by FeliksLv on 2025/10/6.
//

#import <Foundation/Foundation.h>
#if __has_include(<CocoaLumberjack/CocoaLumberjack.h>)
#import <CocoaLumberjack/CocoaLumberjack.h>
#else
#import <CocoaLumberjack/DDLog.h>
#import <CocoaLumberjack/DDLogMacros.h>
#endif

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSUInteger, MarsXLoggerCompressMode) {
    MarsXLoggerCompressModeZlib = 0,
    MarsXLoggerCompressModeZstd = 1
};

typedef NS_ENUM(NSUInteger, MarsXLoggerLevel) {
    MarsXLoggerLevelVerbose = 0,
    MarsXLoggerLevelDebug,
    MarsXLoggerLevelInfo,
    MarsXLoggerLevelWarn,
    MarsXLoggerLevelError,
    MarsXLoggerLevelFatal,
    MarsXLoggerLevelNone,
};

/// MarsXLogger 配置类
@interface MarsXLoggerConfig : NSObject

/// 相对日志目录，iOS 基于 Documents，macOS 基于 Library/Logs/<应用标识>。
@property (nonatomic, copy) NSString *logDir;

/// 日志文件名前缀
@property (nonatomic, copy, nullable) NSString *namePrefix;

/// 缓存天数
@property (nonatomic, assign) NSUInteger cacheDays;

/// 单卷分卷阈值（字节），默认 0。Mars 在文件超限后的下一批写入时分卷。
@property (nonatomic, assign) uint64_t maximumFileSize;

/// 同目录、同前缀的 .xlog 总配额（字节），默认 0 表示不限。始终保留最新一卷。
@property (nonatomic, assign) uint64_t logFilesDiskQuota;

/// 加密公钥
@property (nonatomic, copy) NSString *pubKey;

/// 压缩模式
@property (nonatomic, assign) MarsXLoggerCompressMode compressMode;

/// 压缩级别 (1-9)
@property (nonatomic, assign) NSUInteger compressLevel;

@end

@interface MarsXLogger : DDAbstractLogger

/// 单例实例
@property (class, nonatomic, readonly) MarsXLogger *shared;

/// 初始化并配置 XLog
/// - Parameter config: MarsXLogger 配置对象
- (void)setupXLog:(MarsXLoggerConfig *)config;

/// 获取日志路径
- (nullable NSURL *)getLogPath;

/// 关闭 XLog
- (void)close;

/// 压缩日志并返回压缩包路径
- (void)zipLogsWithCompletion:(void (^)(NSURL *_Nullable, NSError *_Nullable))completion;

@end

NS_ASSUME_NONNULL_END
