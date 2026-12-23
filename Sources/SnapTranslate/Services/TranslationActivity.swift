import Foundation
import Combine

@MainActor
final class TranslationActivity: ObservableObject {
    static let shared = TranslationActivity()

    @Published private(set) var activeCount: Int = 0

    var isTranslating: Bool { activeCount > 0 }

    private init() {}

    func begin() {
        activeCount += 1
    }

    func end() {
        activeCount = max(0, activeCount - 1)
    }
}
