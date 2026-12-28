// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SigmaCore

/// Rebuild a file from chapters that are already stored. Missing chapters and
/// images are omitted and counted; the result never pretends they were present.
public struct SavedBookExport: Equatable, Sendable {
    public let data: Data
    public let saved: Int
    public let skipped: Int
    public init(data: Data, saved: Int, skipped: Int) {
        self.data = data
        self.saved = saved
        self.skipped = skipped
    }
}

public enum BookExport {
    public static func plainText(book: LibraryRecord, chapters: [ChapterRecord], bodies: [String: String], includeChapterHeading: Bool = true) throws -> SavedBookExport {
        let chosen = try selection(book: book, chapters: chapters, bodies: bodies, assets: [:])
        var data = Data((book.title + "\n" + book.author).utf8)
        for chapter in chosen.chapters {
            try ReaderTextTools.appendChapter(title: includeChapterHeading ? chapter.title : "", text: chosen.bodies[chapter.url] ?? "", to: &data)
        }
        return SavedBookExport(data: data, saved: chosen.chapters.count, skipped: chosen.skipped)
    }

    public static func epub(book: LibraryRecord, chapters: [ChapterRecord], bodies: [String: String], assets: [String: Data], includeChapterHeading: Bool = true) throws -> SavedBookExport {
        let chosen = try selection(book: book, chapters: chapters, bodies: bodies, assets: assets)
        let data = try EPUBExporter.build(book: chosen.book, chapters: chosen.chapters, bodies: chosen.bodies, assets: chosen.assets, includeChapterHeading: includeChapterHeading)
        return SavedBookExport(data: data, saved: chosen.chapters.count, skipped: chosen.skipped)
    }

    private struct Selection {
        let book: LibraryRecord
        let chapters: [ChapterRecord]
        let bodies: [String: String]
        let assets: [String: Data]
        let skipped: Int
    }

    private static func selection(book: LibraryRecord, chapters: [ChapterRecord], bodies: [String: String], assets: [String: Data]) throws -> Selection {
        var seenURL = Set<String>()
        var seenIndex = Set<Int>()
        var kept: [ChapterRecord] = []
        var texts: [String: String] = [:]
        var pictures: [String: Data] = [:]
        var skipped = 0
        for chapter in chapters.sorted(by: { $0.index < $1.index }) {
            let text = bodies[chapter.url] ?? ""
            guard chapter.bookURL == book.id, !chapter.url.isEmpty, seenURL.insert(chapter.url).inserted, seenIndex.insert(chapter.index).inserted, !text.isEmpty else {
                skipped += 1
                continue
            }
            let images = chapter.localImageAssets.filter { key in
                guard let data = assets[key], data.count <= 1024 * 1024, data.starts(with: [0xff, 0xd8, 0xff]) else { return false }
                return true
            }
            var fields = chapter.fields
            fields["readerImageAssets"] = .array(images.map { .string($0) })
            kept.append(ChapterRecord(fields: fields))
            texts[chapter.url] = text
            for key in images { pictures[key] = assets[key] }
        }
        guard !kept.isEmpty else { throw EPUBExportError.missing }
        var bookFields = book.fields
        if let cover = book.localCoverAsset, pictures[cover] == nil { bookFields.removeValue(forKey: "readerCoverAsset") }
        return Selection(book: LibraryRecord(fields: bookFields), chapters: kept, bodies: texts, assets: pictures, skipped: skipped)
    }
}
