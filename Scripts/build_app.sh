#!/bin/bash
# Arhivar.app paketini derler ve hazırlar (Apple Silicon / arm64).
#
# Ortam değişkenleri:
#   SEVENZIP_DIR  Pakete eklenecek 7-Zip klasörü (varsayılan: Vendor/7-Zip)
#   CONFIG        debug | release (varsayılan: release)
#   ARCHS         Derlenecek mimari (varsayılan: "arm64"; yalnızca bu Mac için: ARCHS=native)
#   SIGN_IDENTITY İmza kimliği (varsayılan: "-", ad-hoc). Ör. "Developer ID Application: Ad (TAKIM)";
#                 ad-hoc dışındaki kimliklerde noter onayı için zaman damgası eklenir.
#
# Sertleştirilmiş çalışma zamanı (hardened runtime) her imzada açıktır: DYLD_INSERT_LIBRARIES ile kod enjeksiyonunu ve
# imzasız kitaplık yüklemeyi engeller. Uygulama JIT, eklenti yükleme ya da başka uygulamalara Apple olayı gönderme
# kullanmadığı için hiçbir istisna yetkisi (entitlement) verilmez; Hızlı Bakış eklentisi yalnızca kendi kum havuzu
# yetkilerini (Support/QuickLook.entitlements) taşır.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SEVENZIP_DIR="${SEVENZIP_DIR:-$ROOT/Vendor/7-Zip}"
CONFIG="${CONFIG:-release}"
ARCHS="${ARCHS:-arm64}"
APP="$ROOT/build/Arhivar.app"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
SIGN_ARGS=(--force --sign "$SIGN_IDENTITY" --options runtime)
if [ "$SIGN_IDENTITY" != "-" ]; then SIGN_ARGS+=(--timestamp); fi

BUILD_ARGS=(-c "$CONFIG" --package-path "$ROOT")
if [ "$ARCHS" != "native" ]; then
  for arch in $ARCHS; do BUILD_ARGS+=(--arch "$arch"); done
fi

echo "▸ Swift paketi derleniyor ($CONFIG, ${ARCHS})…"
swift build "${BUILD_ARGS[@]}"
BIN_DIR="$(swift build "${BUILD_ARGS[@]}" --show-bin-path)"

# Kestirmeler (App Intents) meta verisi. Derleyici sabit değerleri (*.swiftconstvalues) üretir; Xcode'un derleme sırasında
# yaptığı gibi bunlardan Metadata.appintents paketini appintentsmetadataprocessor oluşturur. Meta veri mimariden
# bağımsızdır; derlenen ilk mimarinin dosyaları kullanılır.
echo "▸ Kestirmeler meta verisi üretiliyor…"
CONFIG_DIR="$(printf '%s' "${CONFIG:0:1}" | tr '[:lower:]' '[:upper:]')${CONFIG:1}"
if [ "$ARCHS" = "native" ]; then META_ARCH="$(uname -m)"; else META_ARCH="${ARCHS%% *}"; fi
OBJ_DIR="$ROOT/.build/out/Intermediates.noindex/Arhivar.build/$CONFIG_DIR/Arhivar-p.build/Objects-normal/$META_ARCH"
INTENTS_DIR="$ROOT/.build/appintents"
rm -rf "$INTENTS_DIR"
mkdir -p "$INTENTS_DIR"
find "$OBJ_DIR" -maxdepth 1 -name "*.swiftconstvalues" > "$INTENTS_DIR/constvalues.txt" 2>/dev/null || true
if [ ! -s "$INTENTS_DIR/constvalues.txt" ] || [ ! -f "$OBJ_DIR/Arhivar.SwiftFileList" ]; then
  echo "⚠ Sabit değer dosyaları bulunamadı ($OBJ_DIR); Kestirmeler meta verisi üretilemedi." >&2
  exit 1
fi
TOOLCHAIN_DIR="$(dirname "$(dirname "$(dirname "$(xcrun --find swiftc)")")")"
MIN_MACOS="$(/usr/libexec/PlistBuddy -c "Print :LSMinimumSystemVersion" "$ROOT/Support/Info.plist")"
xcrun appintentsmetadataprocessor \
  --output "$INTENTS_DIR" \
  --toolchain-dir "$TOOLCHAIN_DIR" \
  --module-name Arhivar \
  --sdk-root "$(xcrun --sdk macosx --show-sdk-path)" \
  --xcode-version "$(xcodebuild -version | awk '/Build version/ { print $3 }')" \
  --platform-family macOS \
  --deployment-target "$MIN_MACOS" \
  --target-triple "$META_ARCH-apple-macos$MIN_MACOS" \
  --source-file-list "$OBJ_DIR/Arhivar.SwiftFileList" \
  --swift-const-vals-list "$INTENTS_DIR/constvalues.txt" \
  --force >/dev/null 2>"$INTENTS_DIR/processor.log" || { cat "$INTENTS_DIR/processor.log" >&2; exit 1; }
[ -d "$INTENTS_DIR/Metadata.appintents" ] || { echo "⚠ Metadata.appintents üretilmedi." >&2; cat "$INTENTS_DIR/processor.log" >&2; exit 1; }

if [ ! -f "$ROOT/Resources/AppIcon.icns" ]; then
  echo "▸ Uygulama simgesi çiziliyor…"
  swift "$ROOT/Scripts/make_icon.swift" "$ROOT/Resources/AppIcon.icns"
fi
if [ ! -f "$ROOT/Resources/DocumentIcons/zip.icns" ]; then
  echo "▸ Belge simgeleri çiziliyor…"
  swift "$ROOT/Scripts/make_document_icons.swift" "$ROOT/Resources/DocumentIcons"
fi

echo "▸ Paket hazırlanıyor…"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/Arhivar" "$APP/Contents/MacOS/Arhivar"
# Komut satırı aracı: uygulamanın kendi ikilisine giden bağlantı. İkili bu adla çağrılınca pencere açmaz, komutu çalıştırır.
ln -s Arhivar "$APP/Contents/MacOS/arhivar-cli"
cp "$ROOT/Support/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/"
# Arhivar varsayılan uygulama olduğunda Finder'ın arşivlerde gösterdiği belge simgeleri (Info.plist: CFBundleTypeIconFile).
cp "$ROOT/Resources/DocumentIcons/"*.icns "$APP/Contents/Resources/"
cp -R "$ROOT/Resources/"*.lproj "$APP/Contents/Resources/"
# Kestirmeler eylemleri yalnızca Takım Kimliği taşıyan bir imzayla pakete girer: macOS, ad-hoc imzalı uygulamanın eylem
# bağlantısını reddeder (eylem Kestirmeler'de görünür ama çalışmaz). Ad-hoc derlemede meta veri üretilir, pakete konmaz.
if [ "$SIGN_IDENTITY" != "-" ]; then
  cp -R "$INTENTS_DIR/Metadata.appintents" "$APP/Contents/Resources/Metadata.appintents"
else
  echo "▸ Kestirmeler eylemleri pakete konmadı: ad-hoc imza (SIGN_IDENTITY ile imzalanınca eklenir)."
fi
cp "$ROOT/Scripts/update-7zip.sh" "$APP/Contents/Resources/update-7zip.sh"
chmod 755 "$APP/Contents/Resources/update-7zip.sh"
cp "$ROOT/LICENSE" "$APP/Contents/Resources/Arhivar-License.txt"
cp "$ROOT/THIRD_PARTY_NOTICES.md" "$APP/Contents/Resources/Third-Party-Notices.txt"

if [ -x "$SEVENZIP_DIR/7zz" ]; then
  echo "▸ 7-Zip motoru ekleniyor: $SEVENZIP_DIR/7zz"
  cp "$SEVENZIP_DIR/7zz" "$APP/Contents/MacOS/7zz"
  if [ -f "$SEVENZIP_DIR/License.txt" ]; then
    cp "$SEVENZIP_DIR/License.txt" "$APP/Contents/Resources/7-Zip-License.txt"
  fi
  if [ -d "$SEVENZIP_DIR/MANUAL" ]; then
    cp -R "$SEVENZIP_DIR/MANUAL" "$APP/Contents/Resources/Manual"
    find "$APP/Contents/Resources/Manual" -name .DS_Store -delete
  fi
  codesign "${SIGN_ARGS[@]}" "$APP/Contents/MacOS/7zz"
else
  echo "⚠ $SEVENZIP_DIR/7zz bulunamadı. Önce ./Scripts/update-7zip.sh install çalıştırın." >&2
  exit 1
fi

if [ -f "$BIN_DIR/ArhivarQuickLook" ]; then
  echo "▸ Quick Look eklentisi paketleniyor: ArhivarQuickLook.appex"
  QL_APPEX="$APP/Contents/PlugIns/ArhivarQuickLook.appex"
  mkdir -p "$QL_APPEX/Contents/MacOS" "$QL_APPEX/Contents/Resources"
  cp "$BIN_DIR/ArhivarQuickLook" "$QL_APPEX/Contents/MacOS/ArhivarQuickLook"
  cp "$ROOT/Support/QuickLook-Info.plist" "$QL_APPEX/Contents/Info.plist"
  # Eklenti kendi paketinden okur (kum havuzu): arayüz metin tabloları da içine kopyalanır. Uygulamanın
  # InfoPlist.strings'i (adı "Arhivar") yerine eklentinin kendi adını taşıyan InfoPlist.strings kullanılır.
  for LPROJ in "$ROOT/Resources/"*.lproj; do
    LANG_DIR="$QL_APPEX/Contents/Resources/$(basename "$LPROJ")"
    mkdir -p "$LANG_DIR"
    cp "$LPROJ/Localizable.strings" "$LANG_DIR/"
    cp "$ROOT/Support/QuickLook/$(basename "$LPROJ")/InfoPlist.strings" "$LANG_DIR/"
  done
  codesign "${SIGN_ARGS[@]}" --entitlements "$ROOT/Support/QuickLook.entitlements" "$QL_APPEX"
fi

if [ "$SIGN_IDENTITY" = "-" ]; then echo "▸ Ad-hoc imzalanıyor…"; else echo "▸ İmzalanıyor: $SIGN_IDENTITY"; fi
codesign "${SIGN_ARGS[@]}" "$APP"
echo "▸ Mimariler: $(lipo -archs "$APP/Contents/MacOS/Arhivar")"
echo "✓ Hazır: $APP"
