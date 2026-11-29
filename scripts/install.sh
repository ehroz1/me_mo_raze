#!/usr/bin/env bash
set -euo pipefail

if [[ "$(uname -s)" != "Darwin" ]]; then
    echo "Ошибка: me_mo_raze предназначен только для macOS." >&2
    exit 1
fi

echo "==> Установка me_mo_raze на ваш Mac..."

if ! command -v swift >/dev/null 2>&1; then
    echo "Не найдены инструменты командной строки Apple (Swift)."
    echo "Сейчас откроется стандартное окно установки Xcode Command Line Tools — подтвердите установку и запустите команду повторно."
    xcode-select --install || true
    exit 1
fi

TMP_WORK="$(mktemp -d)"
cleanup() {
    rm -rf "$TMP_WORK"
}
trap cleanup EXIT

echo "==> Загрузка исходного кода..."
git clone --depth=1 -b feat/macos-menubar-app https://github.com/ehroz1/me_mo_raze.git "$TMP_WORK/me_mo_raze"

cd "$TMP_WORK/me_mo_raze"
chmod +x scripts/build_app.sh
./scripts/build_app.sh

# Останавливаем предыдущую запущенную версию, если она была открыта
killall me_mo_raze >/dev/null 2>&1 || true

TARGET_DIR="/Applications"
if [[ ! -w "/Applications" ]]; then
    TARGET_DIR="$HOME/Applications"
    mkdir -p "$TARGET_DIR"
fi

DEST_APP="$TARGET_DIR/me_mo_raze.app"
rm -rf "$DEST_APP"
cp -R "dist/me_mo_raze.app" "$DEST_APP"
xattr -cr "$DEST_APP" >/dev/null 2>&1 || true

echo "==> Запуск me_mo_raze в верхнем меню-баре..."
open "$DEST_APP"

echo ""
echo "✅ Успешно установлено в: $DEST_APP"
echo "Иконка индикатора памяти me_mo_raze уже появилась в верхнем меню-баре macOS (справа вверху)!"
