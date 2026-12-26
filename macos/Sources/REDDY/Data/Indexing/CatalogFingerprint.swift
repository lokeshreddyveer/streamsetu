import Foundation
import CryptoKit

/// Collects the fields of catalog items into a hash without building a text for each item (turning a hundred thousand items into strings cost seconds of CPU on every refresh).
/// Every value is written with a type marker or a length, so two different field lists can never produce the same bytes.
struct FingerprintWriter {
    private var hash = SHA256()
    private var buffer = [UInt8]()

    init() { buffer.reserveCapacity(70_000) }

    mutating func add(_ s: String?) {
        guard let s else { buffer.append(0); return }
        buffer.append(1)
        var n = UInt32(truncatingIfNeeded: s.utf8.count)
        withUnsafeBytes(of: &n) { buffer.append(contentsOf: $0) }
        buffer.append(contentsOf: s.utf8)
        flushIfFull()
    }

    mutating func add(_ v: Int?) {
        guard var v else { buffer.append(0); return }
        buffer.append(2)
        withUnsafeBytes(of: &v) { buffer.append(contentsOf: $0) }
    }

    mutating func add(_ v: Double?) {
        guard let v else { buffer.append(0); return }
        buffer.append(3)
        var bits = v.bitPattern
        withUnsafeBytes(of: &bits) { buffer.append(contentsOf: $0) }
    }

    mutating func add(_ d: Date?) { add(d.map { $0.timeIntervalSinceReferenceDate }) }
    mutating func add(_ b: Bool) { buffer.append(b ? 5 : 4) }
    mutating func add(_ u: UUID) { var x = u.uuid; buffer.append(6); withUnsafeBytes(of: &x) { buffer.append(contentsOf: $0) } }

    private mutating func flushIfFull() {
        guard buffer.count >= 65_536 else { return }
        hash.update(data: buffer)
        buffer.removeAll(keepingCapacity: true)
    }

    mutating func finish() -> String {
        if !buffer.isEmpty { hash.update(data: buffer); buffer.removeAll(keepingCapacity: true) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

/// Everything the importer writes for an item, fed in a fixed order. When the importer starts reading another field, add it here and raise `CatalogIndexer.fingerprintVersion`.
protocol CatalogFingerprintable { func feed(_ w: inout FingerprintWriter) }

extension CatalogCategory: CatalogFingerprintable {
    func feed(_ w: inout FingerprintWriter) {
        w.add(id); w.add(sourceID); w.add(kind.rawValue); w.add(providerID); w.add(name); w.add(sortOrder); w.add(itemCount); w.add(isLocked)
    }
}

extension Movie: CatalogFingerprintable {
    func feed(_ w: inout FingerprintWriter) {
        w.add(id); w.add(sourceID); w.add(providerID); w.add(title); w.add(normalizedTitle); w.add(overview); w.add(posterURL); w.add(backdropURL)
        w.add(releaseYear); w.add(durationSeconds); w.add(genre); w.add(rating); w.add(categoryID); w.add(categoryName); w.add(streamRef)
        w.add(addedAt); w.add(detailFetchedAt); w.add(isFavorite)
    }
}

extension Series: CatalogFingerprintable {
    func feed(_ w: inout FingerprintWriter) {
        w.add(id); w.add(sourceID); w.add(providerID); w.add(title); w.add(normalizedTitle); w.add(overview); w.add(posterURL); w.add(backdropURL)
        w.add(genre); w.add(releaseYear); w.add(rating); w.add(categoryID); w.add(categoryName); w.add(addedAt); w.add(lastMetadataRefresh); w.add(isFavorite)
    }
}

extension Channel: CatalogFingerprintable {
    func feed(_ w: inout FingerprintWriter) {
        w.add(id); w.add(sourceID); w.add(providerID); w.add(name); w.add(normalizedName); w.add(categoryID); w.add(categoryName); w.add(logoURL); w.add(epgID)
        w.add(language); w.add(country); w.add(resolutionHint); w.add(sortOrder); w.add(streamRef); w.add(groupKey); w.add(isFavorite); w.add(archiveDays)
    }
}
