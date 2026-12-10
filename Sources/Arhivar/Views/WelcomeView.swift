// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import ArhivarCore
import SwiftUI

struct WelcomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings

    var body: some View {
        ScrollView {
            VStack(spacing: 26) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 128, height: 128)
                    .shadow(color: .black.opacity(0.18), radius: 14, y: 6)

                VStack(spacing: 8) {
                    Text(settings.t(.welcomeTitle))
                        .font(.system(size: 30, weight: .bold, design: .rounded))
                    Text(settings.t(.welcomeSubtitle))
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 520)
                }

                GlassEffectContainer(spacing: 12) {
                    HStack(spacing: 12) {
                        Button {
                            model.presentOpenPanel()
                        } label: {
                            Label(settings.t(.menuOpenArchive), systemImage: "folder")
                                .padding(.horizontal, 6)
                        }
                        .buttonStyle(.glassProminent)

                        Button {
                            model.beginCreate()
                        } label: {
                            Label(settings.t(.menuNewArchive), systemImage: "archivebox")
                                .padding(.horizontal, 6)
                        }
                        .buttonStyle(.glass)
                    }
                    .disabled(model.operation != nil)
                    .controlSize(.extraLarge)
                }

                DropZone(isTargeted: model.isDropTargeted, hint: settings.t(.welcomeDropHint))

                Text(settings.t(.welcomeSupportedFormats))
                    .font(.footnote)
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 480)

                EngineStatusView()
                UpdateBanner()
            }
            .padding(40)
            .frame(maxWidth: .infinity)
        }
        .background {
            LinearGradient(
                colors: [Color.accentColor.opacity(0.10), .clear],
                startPoint: .top, endPoint: .center
            )
            .ignoresSafeArea()
        }
    }
}

private struct DropZone: View {
    let isTargeted: Bool
    let hint: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "tray.and.arrow.down")
                .font(.system(size: 36, weight: .light))
                .symbolEffect(.bounce, value: isTargeted)
            Text(hint)
                .font(.headline)
        }
        .foregroundStyle(isTargeted ? Color.accentColor : .secondary)
        .frame(maxWidth: 480, minHeight: 140)
        .background {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                .foregroundStyle(isTargeted ? Color.accentColor : Color.secondary.opacity(0.45))
        }
        .background {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(isTargeted ? Color.accentColor.opacity(0.08) : .clear)
        }
        .scaleEffect(isTargeted ? 1.03 : 1)
        .animation(.spring(duration: 0.3), value: isTargeted)
    }
}

/// 7zz'nin durumunu gösterir; sorun varsa çözüm yollarını sunar.
struct EngineStatusView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings

    var body: some View {
        switch model.engineStatus {
        case .checking:
            Label(settings.t(.engineChecking), systemImage: "hourglass")
                .foregroundStyle(.secondary)
        case .ready(let version):
            Label(settings.t(.engineReady, version), systemImage: "checkmark.seal.fill")
                .foregroundStyle(.green)
                .font(.callout)
        case .missing:
            warning(title: settings.t(.engineMissingTitle), message: settings.t(.engineMissingMessage))
        case .blocked:
            warning(title: settings.t(.engineBlockedTitle), message: settings.t(.engineBlockedMessage))
        }
    }

    private func warning(title: String, message: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.title2)
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.headline)
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button(settings.t(.updateCheck)) {
                        Task { await model.checkForUpdates(interactive: true) }
                    }
                    SettingsLink { Text(settings.t(.buttonOpenSettings)) }
                    Button(settings.t(.settingsEngineCheck)) {
                        Task { await model.refreshEngine() }
                    }
                }
                .buttonStyle(.glass)
            }
        }
        .padding(18)
        .frame(maxWidth: 520, alignment: .leading)
        .glassEffect(.regular.tint(.orange.opacity(0.12)), in: .rect(cornerRadius: 20))
    }
}

/// Yeni Arhivar ya da 7-Zip sürümü bulunduğunda gösterilir: karşılama ekranında burada, arşiv açıkken listenin üstünde.
struct UpdateBanner: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    /// Liste üstündeki şerit: metin tek satırdır (tamamı ipucunda), yüksekliği pencere genişliğine bağlı değildir.
    var compact = false

    var body: some View {
        VStack(spacing: compact ? 8 : 12) {
            appBanner
            engineBanner
        }
    }

    /// Açılıştaki otomatik denetim yalnızca Ayarlar › Gelişmiş'te görünmesin; yeni Arhivar sürümü burada da duyurulur.
    @ViewBuilder
    private var appBanner: some View {
        if let release = model.visibleAppUpdate {
            HStack(spacing: 14) {
                Image(systemName: "sparkles")
                    .font(.title2)
                    .foregroundStyle(.tint)
                message(settings.t(.appUpdateAvailable, release.version, AppInfo.version))
                Spacer(minLength: 8)
                if release.canDownloadAndVerify {
                    Button(settings.t(.appUpdateDownloadAndVerify)) {
                        Task { await model.downloadAndVerifyAppUpdate(release: release) }
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(model.updateDownloadState == .downloading)
                } else {
                    Button(settings.t(.appUpdateDownload)) { model.openAppDownload() }
                        .buttonStyle(.glassProminent)
                }
                Button(settings.t(.updateLater)) { model.dismissUpdateBanner(.app, version: release.version) }
                    .buttonStyle(.glass)
            }
            .padding(14)
            .frame(maxWidth: compact ? .infinity : 520)
            .glassEffect(.regular, in: .rect(cornerRadius: 18))
        }
    }

    @ViewBuilder
    private var engineBanner: some View {
        if let update = model.visibleEngineUpdate {
            HStack(spacing: 14) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.title2)
                    .foregroundStyle(.tint)
                message(settings.t(.updateAvailable, update.latest, update.installed ?? settings.t(.unknown)))
                Spacer(minLength: 8)
                Button(settings.t(.updateInstall, update.latest)) {
                    Task { await model.installUpdate() }
                }
                .buttonStyle(.glassProminent)
                Button(settings.t(.updateLater)) { model.dismissUpdateBanner(.engine, version: update.latest) }
                    .buttonStyle(.glass)
            }
            .padding(14)
            .frame(maxWidth: compact ? .infinity : 520)
            .glassEffect(.regular, in: .rect(cornerRadius: 18))
        } else if case .installing(let version) = model.updateState {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text(settings.t(.updateInstalling, version)).font(.callout)
            }
            .padding(14)
            .glassEffect(.regular, in: .capsule)
        }
    }

    /// Duyuru metni; şeritte tek satıra sığmazsa kesilir, tamamı ipucunda okunur.
    @ViewBuilder
    private func message(_ text: String) -> some View {
        if compact {
            Text(text)
                .font(.callout)
                .lineLimit(1)
                .truncationMode(.tail)
                .help(text)
        } else {
            Text(text)
                .font(.callout)
        }
    }
}
