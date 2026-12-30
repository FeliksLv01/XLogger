import CocoaLumberjack
import XCTest
import XLogger
import ZipArchive

final class XLoggerTests: XCTestCase {
    func testWriteAndExport() throws {
        let config = MarsXLoggerConfig()
        config.logDir = "/XLoggerTests-\(UUID().uuidString)"
        config.namePrefix = "test"
        let logger = MarsXLogger.shared
        logger.setupXLog(config)

        let directory = try XCTUnwrap(logger.getLogPath())
        let files = FileManager.default
        defer {
            logger.close()
            try? files.removeItem(at: directory)
        }
        #if os(macOS)
        let library = try XCTUnwrap(files.urls(for: .libraryDirectory, in: .userDomainMask).first)
        let identifier = Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName
        XCTAssertEqual(directory.deletingLastPathComponent().path,
                       library.appendingPathComponent("Logs").appendingPathComponent(identifier).path)
        #endif

        DDLog.add(logger)
        defer { DDLog.remove(logger) }
        // Mars writes a header when opening the log. Only count bytes added after that.
        DDLog.flushLog()
        let initialFiles = try files.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        let headerSize = try initialFiles.filter { $0.pathExtension == "xlog" }
            .reduce(0) { try $0 + Data(contentsOf: $1).count }

        let message = DDLogMessage(format: "test", formatted: "test", level: .info, flag: .info,
                                   context: 0, file: #file, function: #function, line: #line,
                                   tag: nil, options: [], timestamp: Date())
        DDLog.log(asynchronous: false, message: message)
        DDLog.flushLog()

        let entries = try files.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        let log = try XCTUnwrap(entries.first { $0.pathExtension == "xlog" })
        let data = try Data(contentsOf: log)
        XCTAssertGreaterThan(data.count, headerSize)

        let exported = expectation(description: "Exported logs")
        logger.zipLogs { archive, error in
            defer { exported.fulfill() }
            XCTAssertNil(error)
            guard let archive else { return XCTFail("Missing log archive") }
            let files = FileManager.default
            let output = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer {
                try? files.removeItem(at: archive)
                try? files.removeItem(at: output)
            }
            XCTAssertTrue(SSZipArchive.unzipFile(atPath: archive.path, toDestination: output.path))
            let copy = output.appendingPathComponent(log.lastPathComponent)
            XCTAssertEqual(try? Data(contentsOf: copy), data)
        }
        wait(for: [exported], timeout: 10)
    }
}

extension XLoggerTests {
    private func withLogger(fileSize: UInt64 = 0, quota: UInt64 = 0,
                            _ body: (URL) throws -> Void) throws {
        let config = MarsXLoggerConfig()
        config.logDir = "XLoggerTests-\(UUID().uuidString)"
        config.namePrefix = "test"
        config.maximumFileSize = fileSize
        config.logFilesDiskQuota = quota
        let logger = MarsXLogger.shared
        logger.setupXLog(config)
        let directory = try XCTUnwrap(logger.getLogPath())
        DDLog.add(logger)
        defer {
            DDLog.remove(logger)
            logger.close()
            try? FileManager.default.removeItem(at: directory)
        }
        DDLog.flushLog()
        try body(directory)
    }

    private func writeBatch() {
        let text = (0..<64).map { _ in UUID().uuidString }.joined()
        let message = DDLogMessage(format: text, formatted: text, level: .info, flag: .info,
                                   context: 0, file: #file, function: #function, line: #line,
                                   tag: nil, options: [], timestamp: Date())
        DDLog.log(asynchronous: false, message: message)
        DDLog.flushLog()
    }

    private func volumes(_ directory: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: directory.path).filter { $0.hasSuffix(".xlog") }
    }

    func testMarsRotatesAndResetsThreshold() throws {
        XCTAssertEqual(MarsXLoggerConfig().maximumFileSize, 0)
        XCTAssertEqual(MarsXLoggerConfig().logFilesDiskQuota, 0)
        try withLogger(fileSize: 512) { directory in
            writeBatch()
            writeBatch()
            XCTAssertGreaterThan(try volumes(directory).count, 1)
        }
        try withLogger { directory in
            writeBatch()
            writeBatch()
            XCTAssertEqual(try volumes(directory).count, 1)
        }
    }

    func testQuotaAloneRotatesAndKeepsOversizedLatestVolume() throws {
        try withLogger(quota: 128) { directory in
            writeBatch()
            let previous = try volumes(directory)
            writeBatch()
            let current = try volumes(directory)
            XCTAssertEqual(current.count, 1)
            XCTAssertNotEqual(previous, current)
        }
    }

    func testQuotaRemovesOldestVolumesOnly() throws {
        try withLogger(quota: 32768) { directory in
            let files = FileManager.default
            let old = "test_20200101_2.xlog"
            let recent = "test_20200101_10.xlog"
            let untouched = ["other_20200101.xlog", "test_extra_20200101.xlog", "test_20200101.txt"]
            for name in [old, recent] + untouched {
                try Data(count: 18000).write(to: directory.appendingPathComponent(name))
            }
            let link = directory.appendingPathComponent("test_20190101.xlog")
            try files.createSymbolicLink(at: link, withDestinationURL: directory.appendingPathComponent(recent))
            DDLog.flushLog()
            let names = try files.contentsOfDirectory(atPath: directory.path)
            XCTAssertFalse(names.contains(old))
            for name in untouched + [recent, link.lastPathComponent] {
                XCTAssertTrue(names.contains(name), name)
            }
        }
    }
}
