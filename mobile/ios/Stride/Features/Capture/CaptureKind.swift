import Foundation
import StrideKit

/// What a new task is: Work or Defect, the two types the New task sheet
/// offers (design 6.11). A goal is planned on the web.
enum CaptureKind: String, CaseIterable, Identifiable, Sendable {
    case work
    case defect

    var id: Self { self }

    var label: LocalizedStringResource {
        switch self {
        case .work: .captureWork
        case .defect: .captureDefect
        }
    }

    /// The `type` the API takes.
    var payload: Components.Schemas.MeCaptureRequest._TypePayload {
        switch self {
        case .work: .work
        case .defect: .defect
        }
    }
}
