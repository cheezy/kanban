import Foundation
import Testing

@testable import Stride
@testable import StrideKit

/// How the size of a change reads when it has no changed lines, as a renamed,
/// moved or binary file leaves it.
extension ReviewModelTests {
    @Test(
        "zero lines has its own sentence",
        arguments: [
            ("de", "3 Dateien"), ("en", "3 files"), ("es", "3 archivos"), ("fr", "3 fichiers"),
            ("ja", "3件のファイル"), ("pt", "3 arquivos"), ("zh-Hans", "3 个文件"),
        ]
    )
    func zeroLines(locale: String, text: String) {
        #expect(ReviewChangeSize(files: 3, changedLines: 0).text(in: Locale(identifier: locale)) == text)
    }

    /// The server sends counts, never that a file was renamed, so a rename
    /// reads as its one file and claims no changed line.
    @Test(
        "a rename reads as a rename",
        arguments: [
            ("de", "1 Datei"), ("en", "1 file"), ("es", "1 archivo"), ("fr", "1 fichier"),
            ("ja", "1件のファイル"), ("pt", "1 arquivo"), ("zh-Hans", "1 个文件"),
        ]
    )
    func rename(locale: String, text: String) {
        #expect(ReviewChangeSize(files: 1, changedLines: 0).text(in: Locale(identifier: locale)) == text)
    }

    @Test(
        "zero files and zero lines have their own text",
        arguments: [
            (files: Int?.some(0), lines: 0, text: "0 files"),
            // The files could not be counted, so the lines are all it knows.
            (files: nil, lines: 0, text: "0 changed lines"),
            (files: 0, lines: 2, text: "0 files and 2 changed lines"),
            // One line is a line: only none leaves it out.
            (files: 1, lines: 1, text: "1 file and 1 changed line"),
            (files: 3, lines: 188, text: "3 files and 188 changed lines"),
            // A count below none, which no server sends, reads as none.
            (files: 3, lines: -4, text: "3 files"),
        ]
    )
    func zeroFilesAndLines(size: (files: Int?, lines: Int, text: String)) {
        let text = ReviewChangeSize(files: size.files, changedLines: size.lines).text(in: Locale(identifier: "en"))
        #expect(text == size.text)
    }

    @Test("a large rename the server answers reads as its files on the notice")
    func renameFromTheServer() async throws {
        let data = try DecisionFixtures.renamesReview()
        let model = ReviewModel(taskID: 4812, api: FixtureAPI(replacing: [Operations.GetMyReview.id: data]).client)

        await model.load()

        #expect(model.largeChange?.text(in: Locale(identifier: "en")) == "14 files")
    }
}
