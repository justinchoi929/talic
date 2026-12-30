import Foundation

final class Library {
    private let queue = DispatchQueue(label: "com.lineknit.Talic.history", qos: .userInitiated)
    private let history: History
    var onError: ((Error) -> Void)?

    init(file: URL?) throws {
        history = try History(file: file)
        indexNextBatch()
    }

    private func indexNextBatch() {
        run({ try $0.unindexed() }, then: { [weak self] batch in
            guard !batch.isEmpty else { return }
            // 耗时的中文转写不占用数据库队列，启动时也能立即打开历史。
            DispatchQueue.global(qos: .utility).async { [weak self] in
                let fields = batch.map { clip, text in
                    (clip.id, SearchText(title: clip.title, source: clip.source.name, kind: clip.kind,
                                         detail: clip.detail, content: text))
                }
                self?.run({ try $0.indexExisting(fields) }, then: { [weak self] in self?.indexNextBatch() })
            }
        })
    }

    func run<T>(_ work: @escaping (History) throws -> T, then: @escaping (T) -> Void = { _ in }) {
        queue.async {
            do {
                let value = try autoreleasepool { try work(self.history) }
                DispatchQueue.main.async { then(value) }
            } catch {
                DispatchQueue.main.async { self.onError?(error) }
            }
        }
    }

    func finish() { queue.sync {} }
}
