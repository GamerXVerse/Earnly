import CryptoKit
import DeviceCheck
import EarnlySystems
import Foundation

@MainActor
final class GroqPracticeClient {
    enum Failure: Error {
        case invalidResponse
        case rejected(Int, retryAfter: TimeInterval?)
    }

    private let baseURL: URL
    private let defaults: UserDefaults
    private let attest = DCAppAttestService.shared
    private let session: URLSession

    init?(bundle: Bundle = .main, defaults: UserDefaults = .standard) {
        guard let value = bundle.object(forInfoDictionaryKey: "EarnlyPracticeBackendURL") as? String,
              let url = URL(string: value), url.scheme == "https", url.host != nil,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              DCAppAttestService.shared.isSupported else { return nil }
        baseURL = url
        self.defaults = defaults
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 12
        configuration.timeoutIntervalForResource = 14
        configuration.httpShouldSetCookies = false
        session = URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
    }

    private var keyStorageName: String { "earnly.appAttest." + baseURL.absoluteString }

    private struct ChallengeRequest: Encodable {
        let keyID: String
        let purpose: String
    }

    private struct Challenge: Decodable { let nonce: String }

    private struct Enrollment: Encodable {
        let keyID: String
        let nonce: String
        let attestation: Data
    }

    private struct Acknowledgment: Decodable { let enrolled: Bool }

    private struct Generation: Encodable {
        let nonce: String
        let recipes: [SATMathRecipe]
    }

    private struct SignedRequest: Encodable {
        let keyID: String
        let payload: Data
        let assertion: Data
    }

    private struct CandidateResponse: Decodable { let candidates: [SATMathCandidate] }

    func generate(recipes: [SATMathRecipe]) async throws -> [SATMathCandidate] {
        let keyID = try await registeredKey()
        do {
            let challenge: Challenge = try await post("api/attest/challenge", ChallengeRequest(keyID: keyID, purpose: "generate"))
            try Task.checkCancellation()
            let payload = try JSONEncoder().encode(Generation(nonce: challenge.nonce, recipes: recipes))
            let assertion = try await attest.generateAssertion(keyID, clientDataHash: Data(SHA256.hash(data: payload)))
            let response: CandidateResponse = try await post("api/questions/generate",
                                                              SignedRequest(keyID: keyID, payload: payload, assertion: assertion))
            return response.candidates
        } catch Failure.rejected(404, _) {
            // The backend no longer has the enrollment, for example after staging storage resets.
            defaults.removeObject(forKey: keyStorageName)
            throw Failure.rejected(404, retryAfter: nil)
        } catch let error as DCError where error.code == .invalidKey {
            defaults.removeObject(forKey: keyStorageName)
            throw error
        }
    }

    private func registeredKey() async throws -> String {
        if let keyID = defaults.string(forKey: keyStorageName) { return keyID }
        try Task.checkCancellation()
        let keyID = try await attest.generateKey()
        let challenge: Challenge = try await post("api/attest/challenge", ChallengeRequest(keyID: keyID, purpose: "enroll"))
        try Task.checkCancellation()
        let attestation = try await attest.attestKey(keyID, clientDataHash: Data(SHA256.hash(data: Data(challenge.nonce.utf8))))
        let response: Acknowledgment = try await post("api/attest/enroll", Enrollment(keyID: keyID, nonce: challenge.nonce,
                                                                                     attestation: attestation))
        guard response.enrolled else { throw Failure.invalidResponse }
        defaults.set(keyID, forKey: keyStorageName)
        return keyID
    }

    private func post<Body: Encodable, Result: Decodable>(_ path: String, _ body: Body) async throws -> Result {
        try Task.checkCancellation()
        var request = URLRequest(url: baseURL.appending(path: path))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw Failure.invalidResponse }
        guard (200...299).contains(http.statusCode) else {
            throw Failure.rejected(http.statusCode, retryAfter: http.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init))
        }
        guard data.count <= 4096 else { throw Failure.invalidResponse }
        return try JSONDecoder().decode(Result.self, from: data)
    }
}

private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
