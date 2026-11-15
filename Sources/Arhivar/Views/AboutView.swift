// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import ArhivarCore
import SwiftUI

struct AboutView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    @Environment(\.openURL) private var openURL
    @State private var license: LicenseViewerItem?

    var body: some View {
        VStack(spacing: 16) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 116, height: 116)
                .shadow(color: .black.opacity(0.2), radius: 12, y: 5)

            VStack(spacing: 5) {
                Text(settings.t(.appName))
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                Text(settings.t(.aboutVersion, AppInfo.version, AppInfo.build))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Text(settings.t(.appTagline))
                    .font(.callout)
            }

            Divider().padding(.horizontal, 50)

            VStack(spacing: 8) {
                Label(settings.t(.aboutPoweredBy, model.engineVersion ?? settings.t(.unknown)), systemImage: "cpu")
                    .font(.callout.weight(.medium))
                Text(settings.t(.aboutEngineCredit))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            GlassEffectContainer(spacing: 8) {
                Self.buttonGrid(
                    settings: settings,
                    openWebsite: { openURL(AppLinks.website) },
                    openManual: { model.openManual() },
                    openRepository: { openURL(AppLinks.repository) },
                    openLicense: { showLicense($0) }
                )
            }

            Text(settings.t(.aboutCopyright, AppInfo.currentYear))
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, Self.horizontalPadding)
        .padding(.top, 34)
        .padding(.bottom, 24)
        .frame(width: Self.windowWidth)
        .containerBackground(.thickMaterial, for: .window)
        .windowMinimizeBehavior(.disabled)
        .sheet(item: $license) { LicenseViewerSheet(item: $0) }
    }

    static let windowWidth: CGFloat = 500
    static let horizontalPadding: CGFloat = 30
    static var contentWidth: CGFloat { windowWidth - (horizontalPadding * 2) }

    static func buttonGrid(
        settings: AppSettings,
        openWebsite: @escaping () -> Void = {},
        openManual: @escaping () -> Void = {},
        openRepository: @escaping () -> Void = {},
        openLicense: @escaping (LicenseDocument) -> Void = { _ in }
    ) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Button(settings.t(.menuWebsite), systemImage: "globe", action: openWebsite)
                Button(settings.t(.menuManual), systemImage: "book", action: openManual)
                Button(settings.t(.aboutRepository), systemImage: "chevron.left.forwardslash.chevron.right", action: openRepository)
            }
            HStack(spacing: 8) {
                ForEach(LicenseDocument.allCases) { document in
                    Button(settings.t(document.title), systemImage: document.systemImage) { openLicense(document) }
                }
            }
        }
        .buttonStyle(.glass)
        .controlSize(.small)
        .fixedSize(horizontal: true, vertical: false)
    }

    /// Lisans uygulama içinde salt okunur açılır; dosya bulunamazsa (yalnızca 7-Zip için) resmî sayfası açılır.
    private func showLicense(_ document: LicenseDocument) {
        if let text = document.text() {
            license = LicenseViewerItem(document: document, text: text)
        } else if let url = document.fallbackURL {
            openURL(url)
        }
    }
}
