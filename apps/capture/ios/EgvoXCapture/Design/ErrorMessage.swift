import CaptureCore

/// Maps failures to approved copy. Unknown codes show the request reference, never the raw code or server text.
enum ErrorMessage: Equatable {
    case text(CaptureStringKey)
    case network
    case server(requestID: String?)

    init(_ error: any Error) {
        switch error {
        case let error as AuthError:
            self = switch error {
            case .invalidCredentials: .text(.signinErrorCredentials)
            case .emailNotConfirmed: .text(.signinErrorEmailUnconfirmed)
            case .invalidCode: .text(.mfaError)
            case .rateLimited: .text(.errorRateLimitedWait)
            case .sessionExpired: .text(.sessionExpiredTitle)
            case .offline: .network
            case .server: .server(requestID: nil)
            }
        case let failure as TaskBundle.Failure:
            self = .text(failure == .expired ? .errorReservationExpired : .errorProfileSignatureInvalid)
        case let error as APIError where error.captureRefusal != nil: self = .text(error.captureRefusal!.text)
        case let error as APIError:
            self = switch error {
            case .unauthenticated: .text(.sessionExpiredTitle)
            case .deviceRevoked: .text(.errorDeviceRevoked)
            case .offline: .network
            case .rejected(status: 429, _, _, _, _): .text(.errorRateLimitedWait)
            case .rejected(_, _, _, let requestID, _), .invalidResponse(let requestID): .server(requestID: requestID)
            }
        default:
            self = .server(requestID: nil)
        }
    }

    /// Why a recording could not be handed over.
    init(_ problem: Upload.Problem?) { self = problem?.refusal.map { .text($0.text) } ?? .server(requestID: problem?.requestID) }

    @MainActor
    func title(_ text: LanguageSettings) -> String {
        switch self {
        case .text(let key): text(key)
        case .network: text(.errorNetworkTitle)
        case .server: text(.errorServerTitle)
        }
    }

    @MainActor
    func body(_ text: LanguageSettings) -> String? {
        switch self {
        case .network: text(.errorNetworkBody)
        case .server(let requestID?): text(.errorServerBody, requestID)
        case .text, .server: nil
        }
    }
}

private extension CaptureRefusal {
    var text: CaptureStringKey {
        switch self {
        case .taskNotEligible: .errorTaskNotEligible
        case .reservationExpired: .errorReservationExpired
        case .slotsExhausted: .errorSlotsExhausted
        case .taskExpired: .errorTaskExpired
        case .rightsGateIncomplete: .errorRightsGateIncomplete
        case .acknowledgementRequired: .errorCaptureAcknowledgementRequired
        case .consentOutdated: .errorConsentOutdated
        case .slotAlreadyRecorded: .errorSlotAlreadyRecorded
        case .otherSlotOpen: .errorOtherSlotOpen
        case .checksumMismatch: .errorChecksumMismatch
        case .uploadIncomplete: .errorUploadIncomplete
        case .notDiscardable: .errorRecordingNotDiscardable
        }
    }
}
