import Foundation

nonisolated struct LibraryTab: Codable, Identifiable, Hashable {
    let id: String
    let name: String?
    let collectionType: String?

    init(_ item: MediaItem) {
        id = item.id
        name = item.name
        collectionType = item.collectionType
    }
}
