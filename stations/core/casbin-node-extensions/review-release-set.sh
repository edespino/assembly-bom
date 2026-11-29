#!/usr/bin/env bash
# One source tar and the npm package tarballs staged with this candidate.
# The tarballs are not a second source tree and are not unexpected.
# Do not run apache-validate-release-structure.
set -euo pipefail

NAME="${NAME:?Missing NAME environment variable}"
if [[ "$NAME" != "casbin-node-extensions" ]]; then
  echo "[casbin-node-extensions-review-release-set] ERROR: this step is casbin-node-extensions-only (NAME=${NAME})" >&2
  exit 1
fi

PARTS_DIR="${PARTS_DIR:-$HOME/bom-parts}"
ARTIFACT_PATH="$PARTS_DIR/${NAME}-artifacts"
RELEASE_VERSION="${RELEASE_VERSION:?Missing RELEASE_VERSION}"
expect_src="apache-casbin-node-extensions-${RELEASE_VERSION}-incubating-src.tar.gz"

expected_bin=(
  casbin-basic-adapter-1.3.1-incubating.tgz
  casbin-couchdb-adapter-0.1.1-incubating.tgz
  casbin-etcd-watcher-1.0.1-incubating.tgz
  casbin-express-authz-3.0.3-incubating.tgz
  casbin-expression-eval-5.4.0-incubating.tgz
  casbin-file-adapter-1.0.2-incubating.tgz
  casbin-hapi-authz-1.0.2-incubating.tgz
  casbin-mongo-changestream-watcher-1.3.1-incubating.tgz
  casbin-mongoose-adapter-5.6.2-incubating.tgz
  casbin-prisma-adapter-1.12.1-incubating.tgz
  casbin-pubsub-watcher-1.0.2-incubating.tgz
  casbin-redis-adapter-1.0.5-incubating.tgz
  casbin-redis-watcher-1.2.1-incubating.tgz
  casbin-sequelize-adapter-2.7.2-incubating.tgz
  drizzle-adapter-1.4.1-incubating.tgz
  egg-authz-3.0.1-incubating.tgz
  koa-authz-3.0.2-incubating.tgz
  nest-authz-2.17.1-incubating.tgz
  session-role-manager-0.1.1-incubating.tgz
  typeorm-adapter-1.10.1-incubating.tgz
)

mapfile -t src < <(sed '/^$/d' "$ARTIFACT_PATH/.discovered-src-artifacts")
mapfile -t bin < <(sed '/^$/d' "$ARTIFACT_PATH/.discovered-bin-artifacts" | sort)
IFS=$'\n' expected_sorted=($(printf '%s\n' "${expected_bin[@]}" | sort))
unset IFS

echo "[casbin-node-extensions-review-release-set] Source artifacts: ${#src[@]}"
printf '[casbin-node-extensions-review-release-set]   %s\n' "${src[@]:-}"
echo "[casbin-node-extensions-review-release-set] npm tarballs: ${#bin[@]}"
printf '[casbin-node-extensions-review-release-set]   %s\n' "${bin[@]:-}"

fail=0
if [[ ${#src[@]} -ne 1 || "${src[0]}" != "$expect_src" ]]; then
  echo "[casbin-node-extensions-review-release-set] ERROR: expected exactly $expect_src"
  fail=1
fi
if [[ ${#bin[@]} -ne ${#expected_sorted[@]} ]]; then
  echo "[casbin-node-extensions-review-release-set] ERROR: expected ${#expected_sorted[@]} npm tarballs, found ${#bin[@]}"
  fail=1
else
  for i in "${!expected_sorted[@]}"; do
    if [[ "${bin[$i]}" != "${expected_sorted[$i]}" ]]; then
      echo "[casbin-node-extensions-review-release-set] ERROR: tarball ${bin[$i]} is not ${expected_sorted[$i]}"
      fail=1
    fi
  done
fi
for name in "$expect_src" "${expected_bin[@]}"; do
  case "$name" in
    *incubating*) echo "[casbin-node-extensions-review-release-set] incubating in filename: $name" ;;
    *)
      echo "[casbin-node-extensions-review-release-set] ERROR: filename lacks incubating: $name"
      fail=1
      ;;
  esac
done

if [[ "$fail" -ne 0 ]]; then
  echo "[casbin-node-extensions-review-release-set] RESULT: FAIL"
  exit 1
fi
echo "[casbin-node-extensions-review-release-set] The npm tarballs are in this vote. They are not an unexpected extra."
echo "[casbin-node-extensions-review-release-set] RESULT: PASS"
exit 0
