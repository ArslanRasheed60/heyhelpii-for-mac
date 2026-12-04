import HelpiiDesign
import SwiftUI

/// One small line under the Model or Voice row saying what the tiny test request found. What it costs and the
/// provider's own words are behind the info button; Retry shows only when the provider could not be reached.
public struct KeyCheckLine: View {
    @ObservedObject var check: KeyCheckModel

    public init(check: KeyCheckModel) {
        self.check = check
    }

    public var body: some View {
        if let line = check.line, let status = check.status {
            HStack(spacing: 5) {
                symbol(status)
                Text(line)
                    .font(.system(size: 12))
                    .foregroundStyle(status.blocksSetup ? HomeSpaceTheme.primary : HomeSpaceTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HomeSpaceSettingsInfoButton(check.info, topic: line)
                if check.offersRetry {
                    Button(KeyCheckCopy.retry) { check.retry() }.controlSize(.small)
                }
            }
            .accessibilityElement(children: .contain)
        }
    }

    @ViewBuilder private func symbol(_ status: KeyCheckStatus) -> some View {
        switch status {
        case .checking:
            ProgressView().controlSize(.mini)
        case .working, .rateLimited:
            Image(systemName: "checkmark.circle.fill").font(.system(size: 11)).foregroundStyle(HomeSpaceSettingsPalette.successGreen).accessibilityHidden(true)
        case .keyRefused, .modelUnavailable, .noCredit:
            Image(systemName: "exclamationmark.circle.fill").font(.system(size: 11)).foregroundStyle(HomeSpaceSettingsPalette.warnAmber).accessibilityHidden(true)
        case .unreachable, .unknown:
            Image(systemName: "wifi.exclamationmark").font(.system(size: 10)).foregroundStyle(HomeSpaceTheme.tertiary).accessibilityHidden(true)
        }
    }
}
