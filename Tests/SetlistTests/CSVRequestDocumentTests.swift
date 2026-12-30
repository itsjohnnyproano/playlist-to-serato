import XCTest
@testable import Setlist

final class CSVRequestDocumentTests: XCTestCase {
    func testPlaylistExportMapsColumnsAndPreservesOrderAndRepeats() throws {
        let document = try CSVRequestDocument(
            text: "\u{FEFF}Artist Name(s),Track Name,Release Date\r\nBeyoncé,\"One, Two\",2020\r\nDJ,\"The \"\"Intro\"\" Edit\",2021\r\nBeyoncé,\"One, Two\",2020\r\n"
        )
        let columns = document.suggestedColumns(hasHeader: true)
        XCTAssertEqual(columns.title, 1)
        XCTAssertEqual(columns.artist, 0)

        let preview = document.preview(title: 1, artist: 0, hasHeader: true)
        XCTAssertEqual(preview.songs.map(\.title), ["One, Two", "The \"Intro\" Edit", "One, Two"])
        XCTAssertEqual(preview.songs.map(\.artist), ["Beyoncé", "DJ", "Beyoncé"])
        XCTAssertEqual(preview.skippedRows, 0)
    }

    func testHeaderlessFileSupportsMissingArtistsAndSkipsRowsWithoutTitles() throws {
        let document = try CSVRequestDocument(text: "\"Long\nTrack Title\",,Notes\n,Artist,Notes\nNext Song,Next Artist\nLast Song")
        XCTAssertNil(document.suggestedColumns(hasHeader: false).title)
        XCTAssertEqual(document.columnLabel(0, hasHeader: false), "Column 1")

        let preview = document.preview(title: 0, artist: 1, hasHeader: false)
        XCTAssertEqual(preview.songs.map(\.title), ["Long Track Title", "Next Song", "Last Song"])
        XCTAssertEqual(preview.songs.map(\.artist), ["", "Next Artist", ""])
        XCTAssertEqual(preview.skippedRows, 1)
    }

    func testColumnLimitAppliesToDataRowsWithTrailingEmptyFields() throws {
        let maxWidth = "Title,Artist\nSong,DJ" + String(repeating: ",", count: 254)
        XCTAssertEqual(try CSVRequestDocument(text: maxWidth).columnCount, 256)

        XCTAssertThrowsError(try CSVRequestDocument(text: maxWidth + ",")) {
            XCTAssertEqual($0.localizedDescription, "CSV record 2 exceeds the 256-column limit. Remove unused columns and try again.")
        }
    }

    func testInvalidCSVReportsRecordAndHeadersAloneHaveNoSongs() throws {
        XCTAssertThrowsError(try CSVRequestDocument(text: "Title,Artist\n\"Unclosed,Artist")) {
            XCTAssertEqual($0.localizedDescription, "Check the quotation marks in CSV record 2, then try again.")
        }
        XCTAssertThrowsError(try CSVRequestDocument(text: "Title,Artist\n\"Title\"garbage,Artist"))
        XCTAssertThrowsError(try CSVRequestDocument(text: "\n,\r\n"))
        let document = try CSVRequestDocument(text: "Title,Artist")
        XCTAssertTrue(document.preview(title: 0, artist: 1, hasHeader: true).songs.isEmpty)
    }
}
