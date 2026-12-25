import XCTest
@testable import OrbitRing

final class FinderActionsTests: XCTestCase {
    func testSelectedFolderAndFileLocationsAndArchiveCollision() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let one = root.appendingPathComponent("-a 文本.txt")
        let two = root.appendingPathComponent("b.txt")
        let old = root.appendingPathComponent("归档.zip")
        for file in [one, two, old] { try Data("preserve".utf8).write(to: file) }
        await MainActor.run {
            XCTAssertEqual(FinderActions.folder(for: one).path, root.path)
            XCTAssertEqual(FinderActions.folder(for: root).path, root.path)
        }
        let zipped = try FinderActions.archive([one, two])
        XCTAssertEqual(zipped.lastPathComponent, "归档 2.zip")
        XCTAssertEqual(try Data(contentsOf: zipped).prefix(2), Data("PK".utf8))
        for file in [one, two, old] { XCTAssertEqual(try Data(contentsOf: file), Data("preserve".utf8)) }
        XCTAssertThrowsError(try FinderActions.archive([one, root]))
    }
}
