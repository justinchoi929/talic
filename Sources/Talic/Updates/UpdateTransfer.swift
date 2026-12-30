import Foundation

// 一次请求一个临时会话。不携带网页 Cookie、账户凭据、剪贴板或本机标识。
final class UpdateTransfer: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let limit: Int
    private let progress: (Int) -> Void
    private var completion: ((Result<Data, Error>) -> Void)?
    private var session: URLSession?
    private var bytes = Data()
    private var percent = 0

    init(limit: Int, progress: @escaping (Int) -> Void, completion: @escaping (Result<Data, Error>) -> Void) {
        self.limit = limit
        self.progress = progress
        self.completion = completion
    }

    func start(_ url: URL, configuration: URLSessionConfiguration? = nil) {
        if url.isFileURL {
            DispatchQueue.global(qos: .utility).async { [weak self, limit] in
                let result = Result { try UpdateConfiguration.read(url, limit: limit) }
                DispatchQueue.main.async { [weak self] in self?.finish(result) }
            }
            return
        }
        guard UpdateConfiguration.allowed(url) else { finish(.failure(UpdateError.configuration)); return }
        let configuration = configuration ?? .ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 120
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: .main)
        self.session = session
        session.dataTask(with: url).resume()
    }

    func cancel() {
        completion = nil
        session?.invalidateAndCancel()
        session = nil
    }

    private func finish(_ result: Result<Data, Error>) {
        let callback = completion
        cancel()
        callback?(result)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(request.url.map(UpdateConfiguration.allowed) == true ? request : nil)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              let url = http.url, UpdateConfiguration.allowed(url) else {
            completionHandler(.cancel)
            finish(.failure(UpdateError.network))
            return
        }
        guard response.expectedContentLength <= limit else {
            completionHandler(.cancel)
            finish(.failure(UpdateError.invalid))
            return
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard completion != nil else { return }
        guard data.count <= limit - bytes.count else { finish(.failure(UpdateError.invalid)); return }
        bytes.append(data)
        let next = bytes.count == limit ? 100 : min(99, (bytes.count * 100 + limit / 2) / limit)
        if next != percent { percent = next; progress(next) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { finish(.failure(error)) }
        else { finish(.success(bytes)) }
    }
}
