#!/usr/bin/env bash
# Builds a personal-use Fedora RPM of this branch inside a disposable Fedora container.
# Runs from .github/workflows/winc-fedora-personal.yml; publishes nothing and uses no secrets.
set -euo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd -P)
cd "$root"

machine=$(uname -m)
case "$machine" in
  x86_64) platform=linux-x64 ;;
  aarch64) platform=linux-arm64 ;;
  *) echo "Unsupported architecture: $machine" >&2; exit 1 ;;
esac
version=$(tr -d '[:space:]' < VERSION)
rpm_version=${version//-/\~}
out=${WINC_FEDORA_OUT:-/out}
mkdir -p "$out"

# Build dependencies. The window system libraries are loaded at run time, as in the release build.
dnf -qy --disablerepo=fedora-cisco-openh264 --setopt=install_weak_deps=False \
  --setopt=timeout=30 --setopt=retries=2 install \
  gcc gcc-c++ make pkgconf-pkg-config libxkbcommon-devel wayland-devel \
  libX11-devel libXi-devel libXcursor-devel libXrandr-devel libxcb-devel \
  fontconfig-devel desktop-file-utils rpm-build curl tar gzip xz

toolchain=$(sed -nE 's/^channel = "([^"]+)"/\1/p' rust-toolchain.toml)
[[ -n "$toolchain" ]] || { echo "rust-toolchain.toml names no channel" >&2; exit 1; }
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
if [[ ! -x "$HOME/.cargo/bin/cargo" ]]; then
  fetch() { curl -fsSL --retry 2 --connect-timeout 15 --max-time 120 "$@"; }
  fetch "https://static.rust-lang.org/rustup/dist/$machine-unknown-linux-gnu/rustup-init" -o "$work/rustup-init"
  chmod +x "$work/rustup-init"
  "$work/rustup-init" -y --no-modify-path --profile minimal --default-toolchain "$toolchain"
fi
export PATH="$HOME/.cargo/bin:$PATH"
export CARGO_TERM_COLOR=always
export RUSTUP_TOOLCHAIN="$toolchain"
export CARGO_INCREMENTAL=0

cargo build --release --locked -p winc -p winc-pty
cargo run --release --locked -p xtask -- icons target/release/bundle/icons

# Bundle remote server programs for Linux hosts, so SSH remote folders work without the published
# update channel. The app reads them from /usr/lib/winc when the build has no server manifest.
for target in x86_64-unknown-linux-musl aarch64-unknown-linux-musl; do
  rustup target add --toolchain "$toolchain" "$target" >/dev/null
  env_name="CARGO_TARGET_$(echo "$target" | tr '[:lower:]' '[:upper:]' | tr '-' '_')_LINKER"
  env "$env_name=rust-lld" cargo build --release --locked -p winc-server --target "$target"
done

files="$work/files"
mkdir -p "$files"
install -m755 target/release/winc target/release/winc-pty -t "$files"
install -m644 release/linux/winc.desktop release/linux/winc-url-handler.desktop release/linux/winc.xml \
  crates/winc-app/assets/file-icons/project.svg target/release/bundle/icons/winc.png LICENSE NOTICE \
  -t "$files"
install -m644 release/linux/file-manager/* -t "$files"
install -m755 target/x86_64-unknown-linux-musl/release/winc-server "$files/winc-server-Linux-x86_64"
install -m755 target/aarch64-unknown-linux-musl/release/winc-server "$files/winc-server-Linux-aarch64"

# Keep the upstream spec, adding only the bundled Linux server files.
spec="$work/winc.spec"
awk '
  /^%files$/ && !done {
    print "install -Dm755 \"$src/winc-server-Linux-x86_64\" %{buildroot}%{_prefix}/lib/winc/winc-server-Linux-x86_64"
    print "install -Dm755 \"$src/winc-server-Linux-aarch64\" %{buildroot}%{_prefix}/lib/winc/winc-server-Linux-aarch64"
    print
    done = 1
    next
  }
  { print }
  END {
    print "%{_prefix}/lib/winc/winc-server-Linux-x86_64"
    print "%{_prefix}/lib/winc/winc-server-Linux-aarch64"
  }
' release/linux/rpm/winc.spec > "$spec"

rpmbuild -bb --define "_topdir $work/rpmbuild" --define "winc_version $rpm_version" \
  --define "winc_files $files" "$spec"

built=("$work"/rpmbuild/RPMS/"$machine"/winc-*.rpm)
(("${#built[@]}" == 1)) || {
  echo "expected one RPM, found ${#built[@]}" >&2
  exit 1
}
package="Winc-$version-$platform.rpm"
install -m644 "${built[0]}" "$out/$package"
if [[ -n "${HOST_UID:-}" && -n "${HOST_GID:-}" ]]; then
  chown "$HOST_UID:$HOST_GID" "$out/$package"
fi
{
  echo "version=$version"
  echo "platform=$platform"
  echo "rpm=$package"
} > "$out/build-info.env"
if [[ -n "${HOST_UID:-}" && -n "${HOST_GID:-}" ]]; then
  chown "$HOST_UID:$HOST_GID" "$out/build-info.env"
fi
echo "Built $out/$package"
