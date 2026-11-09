#!/bin/bash
# Stage a self-contained source runtime. Relative pnpm workspace links stay intact.
set -euo pipefail
repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
stage=${1:?Usage: install-runtime.sh DESTDIR}
[[ -d $repo/companion/node_modules && -d $repo/vendor/t3code/node_modules/.pnpm ]] || {
  echo "Run pnpm --dir vendor/t3code install --frozen-lockfile first" >&2; exit 1;
}
install -d "$stage/usr/lib/tomigarchy" "$stage/usr/bin" "$stage/usr/lib/systemd/user"
tar -C "$repo" --exclude='.git' --exclude='.vite-plus' \
  --exclude='test' --exclude='tests' --exclude='*.test.ts' \
  -cf - bin companion vendor/t3code avatars plugin package.json |
  tar -C "$stage/usr/lib/tomigarchy" -xf -
cat > "$stage/usr/bin/tomigarchy-companion" <<'LAUNCHER'
#!/bin/sh
exec /usr/bin/node /usr/lib/tomigarchy/bin/tomigarchy-companion "$@"
LAUNCHER
chmod 755 "$stage/usr/bin/tomigarchy-companion"
install -m 644 "$repo/packaging/tomigarchy-companion.service" "$stage/usr/lib/systemd/user/"
install -m 755 "$repo/packaging/tomigarchy-plugin" "$stage/usr/bin/tomigarchy-plugin"
install -Dm644 "$repo/vendor/t3code/LICENSE" "$stage/usr/share/licenses/tomigarchy/T3-LICENSE"
