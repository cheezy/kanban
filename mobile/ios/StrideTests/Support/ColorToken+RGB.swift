import UIKit

@testable import Stride

extension ColorToken {
    /// The token's red, green and blue in one appearance, as a drawing's
    /// pixels hold them.
    func rgb(in style: UIUserInterfaceStyle) -> [UInt8] {
        let color = UIColor(resource: resource).resolvedColor(with: UITraitCollection(userInterfaceStyle: style))
        let parts = Contrast.components(of: color)

        return [parts.red, parts.green, parts.blue].map { UInt8(($0 * 255).rounded()) }
    }
}
