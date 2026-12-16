#!/usr/bin/env bash
# Sign an ARM64 build and check its identity before publishing it.
set -euo pipefail
umask 077

candidate=${1:?Provide an APK to sign.}
out=${2:?Provide an output directory.}
tools="${ANDROID_HOME:?}/build-tools/36.0.0"
version=$(awk '/^version:/ {print $2}' pubspec.yaml)
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+\+[0-9]+$ ]]
cert=393618f9979beca922c83290cecb825c86ed726cefda37de1f970a84ac8ac146

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
printf '%s' "${ANDROID_KEYSTORE_BASE64:?}" | base64 --decode > "$tmp/release.p12"
unset ANDROID_KEYSTORE_BASE64
apk=Ametsuyu-Files-arm64.apk
"$tools/apksigner" sign --ks "$tmp/release.p12" --ks-key-alias ametsuyu-files \
  --ks-pass env:ANDROID_KEYSTORE_PASSWORD --out "$tmp/$apk" "$candidate"
unset ANDROID_KEYSTORE_PASSWORD

"$tools/apksigner" verify --print-certs "$tmp/$apk" > "$tmp/signers"
actual=$(awk '/^Signer #[0-9]+ certificate SHA-256 digest:/ {print $NF}' "$tmp/signers")
if [[ "$actual" != "$cert" ]]; then
  echo "The APK signer does not match the Ametsuyu Files release key." >&2
  exit 1
fi
"$tools/zipalign" -c -P 16 4 "$tmp/$apk"
"$tools/aapt" dump badging "$tmp/$apk" > "$tmp/badging"
expected="package: name='net.ametsuyu.files' versionCode='${version#*+}' versionName='${version%+*}'"
if [[ $(head -n 1 "$tmp/badging") != "$expected"* ]]; then
  echo "The APK package or version does not match the release." >&2
  exit 1
fi
mkdir -p "$out"
install -m 644 "$tmp/$apk" "$out/$apk"
(cd "$out" && sha256sum "$apk" > "$apk.sha256")
