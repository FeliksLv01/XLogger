# XLogger

XLogger 将 CocoaLumberjack 的日志写入 Mars XLog，支持异步写入、加密、Zlib / Zstd 压缩和 ZIP 导出。

| 平台 | 最低版本 | 架构 |
| --- | --- | --- |
| macOS | 12.0 | arm64、x86_64 |
| iOS 真机 | 15.0 | arm64 |
| iOS 模拟器 | 15.0 | arm64 |

## 安装

### Swift Package Manager

在 Xcode 的 **File → Add Package Dependencies** 中添加 `https://github.com/FeliksLv01/XLogger.git`，选择包含 `Package.swift` 的版本或分支，把 **XLogger** 产品添加到应用 target。也可以用 **Add Local** 选择本仓库目录。

如果应用本身是 Swift 包，可以通过相对路径接入同级目录中的 XLogger。

```swift
// Package.swift 的 dependencies
.package(path: "../XLogger")

// 应用 target 的 dependencies
.product(name: "XLogger", package: "XLogger")
```

SwiftPM 直接读取仓库内的 `XCFrameworks/mars.xcframework`，不需要 Git LFS、CMake 或额外下载脚本。旧版 0.0.7 及以前的标签仍使用 LFS，且没有 SwiftPM 清单。

为保留 iOS 15.0 支持，SwiftPM 使用 ZipArchive 2.4.x。ZipArchive 2.5 及以上要求 iOS 15.5，已依赖这些版本的项目会遇到版本冲突。

### CocoaPods

```ruby
pod 'XLogger', :path => '../XLogger'
```

在 Xcode 27 上，如果 SSZipArchive 的旧部署版本导致构建失败，可在 Podfile 现有的 `post_install` 中为相应 target 设置项目支持的最低版本。

```ruby
post_install do |installer|
  installer.pods_project.targets.each do |target|
    next unless target.name.start_with?('SSZipArchive')
    target.build_configurations.each do |config|
      config.build_settings['MACOSX_DEPLOYMENT_TARGET'] = '12.0' if target.platform_name == :osx
      config.build_settings['IPHONEOS_DEPLOYMENT_TARGET'] = '15.0' if target.platform_name == :ios
    end
  end
end
```

## 使用方法

### Swift

```swift
import CocoaLumberjack
import XLogger

let config = MarsXLoggerConfig()
config.logDir = "xlogger"
config.namePrefix = "myapp"
config.maximumFileSize = 5 * 1024 * 1024
config.logFilesDiskQuota = 15 * 1024 * 1024
let logger = MarsXLogger.shared
logger.setupXLog(config)
DDLog.add(logger)
```

`logDir` 是相对目录，兼容原来的 `"/xlogger"` 写法。iOS 将日志保存在应用的 Documents 下，macOS 使用当前用户或沙盒容器的 `Library/Logs/<Bundle ID>/`，没有 Bundle ID 时使用进程名。用 `logger.getLogPath()` 获取实际路径。

如需立即导出最新日志，先调用 `DDLog.flushLog()`，再调用 `logger.zipLogs`。App 和 Extension 默认使用各自的容器。

### Objective-C

```objc
#import <XLogger/XLogger.h>

static const DDLogLevel ddLogLevel = DDLogLevelVerbose;

// 创建配置对象
MarsXLoggerConfig *config = [[MarsXLoggerConfig alloc] init];
config.logDir = @"/xlogger";  // 日志目录
config.namePrefix = @"myapp"; // 日志文件名前缀
config.cacheDays = 7;         // 缓存天数
config.pubKey = @"";          // 加密公钥（可选）
config.compressMode = MarsXLoggerCompressModeZlib; // 压缩模式
config.compressLevel = 6;     // 压缩级别

// 初始化 XLogger
[[MarsXLogger shared] setupXLog:config];

// 添加到 DDLog
[DDLog addLogger:[MarsXLogger shared]];
```

### 日志记录

使用标准的 CocoaLumberjack 宏进行日志记录：

```objc
// 不同级别的日志
DDLogVerbose(@"详细信息");
DDLogDebug(@"调试信息");
DDLogInfo(@"一般信息");
DDLogWarn(@"警告信息");
DDLogError(@"错误信息");

// 带参数的日志
DDLogInfo(@"用户 %@ 登录成功", username);
DDLogError(@"网络请求失败，错误码: %d", errorCode);
```

### 获取日志路径

```objc
NSURL *logPath = [[MarsXLogger shared] getLogPath];
NSLog(@"日志路径: %@", logPath.path);
```

### 关闭日志

```objc
// 应用退出时关闭日志
[[MarsXLogger shared] close];
```

## 配置选项

### MarsXLoggerConfig

| 属性 | 类型 | 默认值 | 说明 |
|------|------|--------|------|
| `logDir` | NSString* | 必填 | 日志文件存储目录 |
| `namePrefix` | NSString* | nil | 日志文件名前缀 |
| `cacheDays` | NSUInteger | 7 | 日志缓存天数 |
| `maximumFileSize` | uint64_t | 0 | 单卷分卷阈值（字节） |
| `logFilesDiskQuota` | uint64_t | 0 | 同目录、同前缀的日志总配额（字节） |
| `pubKey` | NSString* | @"" | 加密公钥，为空则不加密 |
| `compressMode` | MarsXLoggerCompressMode | Zlib | 压缩模式 |
| `compressLevel` | NSUInteger | 6 | 压缩级别 (1-9) |

### 文件大小与总容量

两个值默认为 0，沿用 Mars 按天写入的行为。上例设置单卷 5 MiB、总配额 15 MiB。

- Mars 在写入下一批数据前检查文件大小。当前卷超过阈值后才会分卷，因此单卷可能超出一个批次。仅设置总配额或单卷阈值大于总配额时，使用总配额作为分卷阈值。
- 启用总配额后，XLogger 在初始化、刷新、关闭时及运行期间每 30 秒检查一次。按文件名中的日期和卷号从旧到新清理，始终保留最新一卷。检查间隔内或最新一卷本身超额时，磁盘占用可能超过配额。
- 配额只计算当前前缀的 `前缀_YYYYMMDD[_卷号].xlog` 普通文件。建议为日志使用独立目录。

### 压缩模式

```objc
typedef NS_ENUM(NSUInteger, MarsXLoggerCompressMode) {
    MarsXLoggerCompressModeZlib = 0,  // Zlib 压缩
    MarsXLoggerCompressModeZstd = 1   // Zstd 压缩
};
```

### 日志级别

```objc
typedef NS_ENUM(NSUInteger, MarsXLoggerLevel) {
    MarsXLoggerLevelVerbose = 0,
    MarsXLoggerLevelDebug,
    MarsXLoggerLevelInfo,
    MarsXLoggerLevelWarn,
    MarsXLoggerLevelError,
    MarsXLoggerLevelFatal,
    MarsXLoggerLevelNone,
};
```

## 高级用法

### 自定义日志格式

```objc
// 设置自定义格式化器
MarsXLogger *logger = [MarsXLogger shared];
logger.logFormatter = [[MyCustomFormatter alloc] init];
[DDLog addLogger:logger];
```

## 维护 Mars 二进制

使用 [FeliksLv01/mars 的 feat/build_xlog_only](https://github.com/FeliksLv01/mars/tree/8615f53ec4d4c5572a68598f7c14d77ca8873fc1)。更新时需要 Xcode、CMake 和 Python 3。

```bash
git clone -b feat/build_xlog_only https://github.com/FeliksLv01/mars.git ../mars
git -C ../mars checkout 8615f53ec4d4c5572a68598f7c14d77ca8873fc1
./script/build-mars.sh ../mars
```

脚本启用 `MARS_XLOG_ONLY` 和 `-fapplication-extension`，生成包含三个平台切片的 `mars.xcframework`，输出位置见最后一行。确认架构后，用产物替换 `XCFrameworks/mars.xcframework`，同步检查 [第三方许可](XCFrameworks/Licenses)，再运行 `swift test` 和 iOS 模拟器测试。
