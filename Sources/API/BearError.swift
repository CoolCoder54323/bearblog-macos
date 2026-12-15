import Foundation

enum BearError: LocalizedError {
    case invalidSubdomain
    case unauthorized
    case forbidden(String?)
    case notFound
    case tooLarge
    case rateLimited(retryAfter: Int?)
    case badRequest(String)
    case storage(String?)
    case server(status: Int, message: String)
    case decoding(Error)
    case transport(Error)

    var errorDescription: String? {
        switch self {
        case .invalidSubdomain:
            return "That doesn't look like a valid Bear subdomain."
        case .unauthorized:
            return "The API key is missing or wrong."
        case .forbidden(let message):
            return message ?? "The blog isn't upgraded, or this key doesn't have access to that."
        case .notFound:
            return "That post, file or path doesn't exist."
        case .tooLarge:
            return "The file is too big (10 MB max)."
        case .rateLimited(let retryAfter):
            if let retryAfter { return "Too many requests. Try again in \(retryAfter)s." }
            return "Too many requests. Try again shortly."
        case .badRequest(let message):
            return message
        case .storage(let message):
            return message ?? "The file couldn't be stored or deleted. Nothing changed, so try again."
        case .server(let status, let message):
            return "Server error (\(status)): \(message)"
        case .decoding(let error):
            return "Couldn't read the server response: \(error.localizedDescription)"
        case .transport(let error):
            return error.localizedDescription
        }
    }
}
