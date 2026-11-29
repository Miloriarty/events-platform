#!/usr/bin/env bash
# Сборка всех образов на своём компьютере (VPS слишком слабый, чтобы собирать на нём).
#
#   deploy/build-images.sh                  только собрать
#   deploy/build-images.sh push             собрать и отправить в реестр (по умолчанию ghcr.io)
#   deploy/build-images.sh ssh user@host    собрать и залить прямо на сервер по ssh, без реестра
#
# Переменные: REGISTRY (ghcr.io/miloriarty), TAG (короткий хэш коммита),
# FRONTEND_DIR (~/Projects/WebStorm/Events-platform-frontend), ENGINE (docker или podman).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
REGISTRY="${REGISTRY:-ghcr.io/miloriarty}"
TAG="${TAG:-$(git -C "$ROOT" rev-parse --short HEAD)}"
FRONTEND_DIR="${FRONTEND_DIR:-$HOME/Projects/WebStorm/Events-platform-frontend}"
ENGINE="${ENGINE:-$(command -v docker >/dev/null && echo docker || echo podman)}"
MODULES=(config-server discovery-server user-service event-service booking-service
         notification-service ticket-pass-service reminder-service api-gateway)

images=()
build() { # <имя> <контекст> [аргументы сборки...]
  local name="$1" ctx="$2"; shift 2
  echo ">>> $name"
  "$ENGINE" build --platform linux/amd64 "$@" \
    -t "$REGISTRY/$name:$TAG" -t "$REGISTRY/$name:latest" "$ctx"
  images+=("$REGISTRY/$name:$TAG" "$REGISTRY/$name:latest")
}

for m in "${MODULES[@]}"; do
  build "events-$m" "$ROOT" --build-arg MODULE="$m"
done
build events-frontend "$FRONTEND_DIR"

case "${1:-}" in
  push)
    for img in "${images[@]}"; do "$ENGINE" push "$img"; done
    echo "Готово. На сервере: cd deploy && docker compose pull && docker compose up -d"
    ;;
  ssh)
    host="${2:?укажите сервер: ssh user@host}"
    # podman кладёт несколько образов в один архив только с --multi-image-archive
    save=("$ENGINE" save)
    [[ "$ENGINE" == podman ]] && save+=(--multi-image-archive)
    "${save[@]}" "${images[@]}" | gzip | ssh "$host" 'gunzip | docker load'
    echo "Готово. На сервере: cd deploy && docker compose up -d"
    ;;
  "") echo "Образы собраны с тегом $TAG" ;;
  *) echo "неизвестная команда: $1" >&2; exit 1 ;;
esac
