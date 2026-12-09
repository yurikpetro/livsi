#!/bin/bash
# =====================================================================
#  LIVSI · обновление 20 — всё в «Товарах» + лёгкие фото:
#   — список «Товары»: цена, скидка (в % или ₽, по желанию до даты), цена на сайте,
#     остаток и статус; массовое редактирование и правка выбранных галочками;
#   — в карточке товара блок «Цена и наличие»; отдельные «Цены» и «Остатки» убраны;
#   — на сайте зачёркнутая старая цена; скидки с прошедшим сроком снимаются сами;
#   — фото из админки (товары, отзывы, «Ты и LIVSI») получают лёгкие WebP-копии.
#  Ставится поверх обновления 19. Запускать от root.
#
#    bash install_catalog20.sh check        — только проверка, ничего не меняет
#    bash install_catalog20.sh              — установка (с бэкапом файлов и базы)
#    bash install_catalog20.sh rollback     — вернуть файлы из последнего бэкапа
# =====================================================================
set -uo pipefail

APP=/var/www/livsi
BACKUPS=/root/livsi-backups
MIGRATIONS=(2026_12_09_140000_product_variant_discounts)
# Собранный файл скриптов страницы (лежит в архиве ниже) и стили, которые
# дописываются к нынешнему файлу стилей сайта.
ASSET_JS="assets/app-VrEkeHjb.js"
CSS_MARK='[data-cookie-settings]{'
CSS_ADD='[data-cookie-settings]{cursor:pointer;text-transform:inherit;letter-spacing:inherit}'
MANIFEST="public/build/manifest.json"
MODE="${1:-install}"
SITE_URL="${SITE_URL:-https://livsi.shop}"
STAMP="$(date +%Y%m%d-%H%M%S)"

red()    { printf '\033[31m%s\033[0m\n' "$*"; }
green()  { printf '\033[32m%s\033[0m\n' "$*"; }
yellow() { printf '\033[33m%s\033[0m\n' "$*"; }
step()   { printf '\n\033[1m— %s\033[0m\n' "$*"; }
die()    { red "ОСТАНОВЛЕНО: $*"; exit 1; }

[ "$(id -u)" -eq 0 ] || die "запусти от root"
[ -f "$APP/artisan" ] || die "не найден проект $APP"
OWNER="$(stat -c %U "$APP/storage")"
art() { (cd "$APP" && runuser -u "$OWNER" -- php artisan "$@"); }

# Файлы, которые правка меняет, и их md5 сейчас на сервере (обновление 19, без учёта CRLF)
CHANGED=(
  "827e9bc58206752daf15ed7a2f91b9dc app/Filament/Resources/Products/Pages/ListProducts.php"
  "7d7e109b7abbc05f982dd64e6f7c82ac app/Filament/Resources/Products/Pages/EditProduct.php"
  "8f925ea47a8a81ff8a29c935afebcef7 app/Filament/Resources/Products/Pages/CreateProduct.php"
  "835b410863303cfc16ddbea123807be5 app/Filament/Resources/Products/Pages/Concerns/SavesProductEditor.php"
  "e09f82df44bad640a7e4655f24e50e4b app/Filament/Resources/Products/Schemas/ProductForm.php"
  "03442a7054855c351b5523271b2f5ea6 app/Models/ProductVariant.php"
  "64f39af40faed62658e221817774c893 app/Support/ImageDerivatives.php"
  "96929b09d12cd629c2fe3a44c2fa233b app/Support/Media.php"
  "3e4cb88467fbf0912d3e4c771d505085 routes/console.php"
  "02796c507b4dce34a8eccdc8a9eb66b2 resources/views/filament/products/editor-styles.blade.php"
  "96363e40422a818daa0464156363c37a resources/views/catalog/show.blade.php"
  "cf1b5f110fbadbe452911d5425c3197b resources/views/components/product-card.blade.php"
  "5bd3894e9069c3b56b0311d0a00f7b0d resources/views/components/ugc-product.blade.php"
  "c64c792c5a106dee6beb5679c301ce65 resources/views/livewire/quick-view.blade.php"
  "71bc5db78b001997d37e85de2c9e47b3 resources/views/partials/reviews.blade.php"
  "d40dcd94d9cee02e0336088eb5c821a0 resources/views/home.blade.php"
  "54e54edcb47923441c38f9cf8a4c950c tests/Feature/CatalogAdminTest.php"
)
# Новые файлы правки (скрипты страницы те же, что в 18.2, — для проверки, что они на месте)
ADDED=(
  "public/build/assets/app-VrEkeHjb.js"
  "app/Filament/Resources/Products/Support/PricingInput.php"
  "app/Services/SiteStockService.php"
  "app/Console/Commands/CatalogEndDiscounts.php"
  "app/Console/Commands/ImagesOptimize.php"
  "database/migrations/2026_12_09_140000_product_variant_discounts.php"
  "resources/views/filament/products/list.blade.php"
)
# Файлы, которые правка убирает, и их md5 сейчас на сервере
REMOVED=(
  "a0f67b3c7249631d91bff78fd2973827 app/Filament/Pages/Catalog/CatalogGridPage.php"
  "3b5dfc8c71848c9d4deb363134f94f4d app/Filament/Pages/Catalog/CatalogPrices.php"
  "0448424f4530be3a26354867bb646574 app/Filament/Pages/Catalog/CatalogStock.php"
  "bdcb2e955544388a85980b215f381e3c resources/views/filament/catalog/grid.blade.php"
)
# Не меняются, но входят в собранный файл скриптов — должны совпадать с ожидаемыми
BUNDLED=(
  "5f8bc6a430cddd1f9c8efd32cb980228 resources/js/ozon-client-check.js"
)

# Сколько адресов в «Битых ссылках»: всего / не решённых (без переадресации и не скрытых) — только числа
bl_count() {
    art tinker --execute 'echo "BL=".\App\Models\MissingPage::query()->count()."/".\App\Filament\Resources\MissingPages\MissingPageResource::open()->count();' 2>/dev/null | grep -o 'BL=[0-9]*/[0-9]*' | head -1 | cut -d= -f2
}

# Товары / артикулы / фото / квоты / сумма выделенного / сумма цен — только числа
data_counts() {
    art tinker --execute 'echo "DC=".\App\Models\Product::count()."/".\App\Models\ProductVariant::count()."/".\App\Models\ProductImage::count()."/".\App\Models\StockQuota::count()."/".\App\Models\StockQuota::sum("allocated")."/".\App\Models\ProductVariant::sum("price");' 2>/dev/null | grep -o 'DC=[0-9/]*' | head -1 | cut -d= -f2
}
catalog_notes() {
    art tinker --execute 'echo "NOPRICE=".\App\Models\ProductVariant::where("price","<=",0)->count()."\n"; echo "HIDDEN=".\App\Models\Product::where("is_active",false)->count()."\n"; echo "MULTI=".\App\Models\Product::has("variants",">",1)->count()."\n"; echo "NOVAR=".\App\Models\Product::doesntHave("variants")->count()."\n"; echo "OLDP=".\App\Models\ProductVariant::whereColumn("compare_at_price",">","price")->count()."\n";' 2>/dev/null | grep -E '^(NOPRICE|HIDDEN|MULTI|NOVAR|OLDP)='
}

payload() { sed -n '/^__PAYLOAD_BELOW__$/,$p' "$0" | tail -n +2 | base64 -d; }

# Какие файлы скриптов и стилей подключает сайт (public/build/manifest.json)
manifest_get() {
    php -r '$m = json_decode((string) @file_get_contents($argv[1]), true); echo is_array($m) ? ($m[$argv[2]]["file"] ?? "") : "";' "$APP/$MANIFEST" "$1"
}
manifest_set() {   # manifest_set СТИЛИ СКРИПТЫ
    php -r '$f = $argv[1]; $m = json_decode(file_get_contents($f), true);
        $m["resources/css/app.css"]["file"] = $argv[2];
        $m["resources/js/app.js"]["file"] = $argv[3];
        unset($m["resources/js/app.js"]["imports"], $m["resources/js/app.js"]["dynamicImports"]);
        file_put_contents($f, json_encode($m, JSON_PRETTY_PRINT | JSON_UNESCAPED_SLASHES)."\n");' "$APP/$MANIFEST" "$1" "$2"
}

# ------------------------------------------------------------- .env
env_get() { grep -E "^$1=" "$APP/.env" | tail -1 | cut -d= -f2- | sed -e 's/^"//' -e 's/"$//'; }
# Сайт проверяем по его главному адресу (APP_URL): второй адрес теперь отвечает переадресацией.
APP_URL_ENV="$(env_get APP_URL 2>/dev/null)"
case "$APP_URL_ENV" in https://*) [ "$SITE_URL" = "https://livsi.shop" ] && SITE_URL="${APP_URL_ENV%/}" ;; esac
env_set() {
    local key="$1" value="$2" line
    if [[ "$value" =~ ^[A-Za-z0-9_.:/+=@-]*$ ]]; then line="$key=$value"; else line="$key=\"${value//\"/\\\"}\""; fi
    if grep -qE "^$key=" "$APP/.env"; then
        KEY="$key" LINE="$line" awk 'BEGIN{k=ENVIRON["KEY"]; l=ENVIRON["LINE"]} index($0, k"=")==1 {print l; next} {print}' "$APP/.env" > "$APP/.env.tmp" \
            && cat "$APP/.env.tmp" > "$APP/.env" && rm -f "$APP/.env.tmp"
    else
        printf '\n%s\n' "$line" >> "$APP/.env"
    fi
}
env_backup() {
    mkdir -p "$BACKUPS"
    cp -p "$APP/.env" "$BACKUPS/env-$STAMP" && chmod 600 "$BACKUPS/env-$STAMP"
    echo "  копия настроек: $BACKUPS/env-$STAMP"
}
provider_of() {
    case "$1" in
        cdek|сдэк) echo cdek ;;
        yandex|yataxi|яндекс) echo yataxi ;;
        ozon|ozondel|озон) echo ozondel ;;
        *) echo "" ;;
    esac
}
env_key_of() { case "$1" in cdek) echo DELIVERY_CDEK ;; yataxi) echo DELIVERY_YANDEX ;; ozondel) echo DELIVERY_OZON ;; esac; }

preflight() {
    step "Проверяю сервер"
    local bad=0 entry file sum now installed=0
    for entry in "${CHANGED[@]}"; do
        sum="${entry%% *}"; file="${entry#* }"
        if [ ! -f "$APP/$file" ]; then red "  нет файла: $file"; bad=1; continue; fi
        # сверяем без учёта концов строк: часть файлов на сервере сохранена с CRLF
        now="$(tr -d '\r' < "$APP/$file" | md5sum | cut -d' ' -f1)"
        if payload | tar -xzO "./$file" 2>/dev/null | tr -d '\r' | md5sum | grep -q "^$now "; then echo "  уже установлено  $file"; installed=$((installed + 1))
        elif [[ "|$sum|" == *"|$now|"* ]]; then echo "  ок  $file"
        else red "  ИЗМЕНЁН разработчиком: $file"; bad=1; fi
    done
    for file in "${ADDED[@]}"; do
        # Тесты на работу сайта не влияют — их прежнюю версию просто заменяем.
        case "$file" in tests/*) continue ;; esac
        if [ -e "$APP/$file" ] && ! payload | tar -xzO "./$file" 2>/dev/null | cmp -s - "$APP/$file"; then
            red "  уже есть другой файл: $file"; bad=1
        fi
    done
    local gone=0
    for entry in "${REMOVED[@]}"; do
        sum="${entry%% *}"; file="${entry#* }"
        if [ ! -e "$APP/$file" ]; then echo "  уже убран  $file"; gone=$((gone + 1))
        elif [ "$(tr -d '\r' < "$APP/$file" | md5sum | cut -d' ' -f1)" = "$sum" ]; then echo "  ок (уберу)  $file"
        else red "  ИЗМЕНЁН разработчиком: $file"; bad=1; fi
    done
    for entry in "${BUNDLED[@]}"; do
        sum="${entry%% *}"; file="${entry#* }"
        now="$(tr -d '\r' < "$APP/$file" 2>/dev/null | md5sum | cut -d' ' -f1)"
        if [[ "|$sum|" == *"|$now|"* ]]; then echo "  ок  $file"; else red "  ИЗМЕНЁН разработчиком: $file"; bad=1; fi
    done
    CUR_CSS="$(manifest_get resources/css/app.css)"; CUR_JS="$(manifest_get resources/js/app.js)"
    if [ -z "$CUR_CSS" ] || [ -z "$CUR_JS" ] || [ ! -f "$APP/public/build/$CUR_CSS" ]; then
        red "  не нашёл собранные скрипты и стили сайта ($MANIFEST)"; bad=1
    else
        echo "  скрипты сайта: $CUR_JS, стили: $CUR_CSS"
    fi
    ALREADY=0; [ "$installed" -eq "${#CHANGED[@]}" ] && [ "$gone" -eq "${#REMOVED[@]}" ] && [ "$CUR_JS" = "$ASSET_JS" ] \
        && [ -n "$CUR_CSS" ] && grep -qF -e "$CSS_MARK" "$APP/public/build/$CUR_CSS" 2>/dev/null && ALREADY=1
    [ "$bad" -eq 0 ] || die "файлы на сервере не такие, как после обновления 19. Если 19 ещё не ставили — сначала поставьте его (install_catalog19.sh), потом это. Иначе их поменял разработчик: ничего не тронуто, пришлите этот вывод — пересоберу правку."
    local notes
    notes="$(catalog_notes)"
    echo "  каталог сейчас: товаров и артикулов — $(data_counts | cut -d/ -f1-2 | tr / ' и ')"
    echo "  артикулов без цены (купить нельзя): $(printf '%s\n' "$notes" | grep '^NOPRICE=' | cut -d= -f2)"
    echo "  скрытых товаров (после «Сохранить» в новом редакторе появятся на сайте): $(printf '%s\n' "$notes" | grep '^HIDDEN=' | cut -d= -f2)"
    echo "  товаров с несколькими артикулами: $(printf '%s\n' "$notes" | grep '^MULTI=' | cut -d= -f2), без артикула: $(printf '%s\n' "$notes" | grep '^NOVAR=' | cut -d= -f2)"
    echo "  артикулов с «ценой до скидки» выше цены (станут скидкой в ₽): $(printf '%s\n' "$notes" | grep '^OLDP=' | cut -d= -f2)"
    GD_WEBP="$(runuser -u "$OWNER" -- php -r 'echo function_exists("imagewebp") && function_exists("imagecreatefromstring") ? 1 : 0;' 2>/dev/null)"
    echo "  GD с WebP для сжатия фото: $([ "$GD_WEBP" = 1 ] && echo есть || echo НЕТ — фото останутся тяжёлыми, нужен пакет php-gd)"

    local pending
    local skip=(-e '^$') m
    for m in "${MIGRATIONS[@]}"; do skip+=(-e "$m"); done
    pending="$(art migrate:status --pending 2>&1 | grep -E '^\s+[0-9]{4}_' | grep -v "${skip[@]}" || true)"
    [ -z "$pending" ] || die "на сервере есть чужие неприменённые миграции, сначала их должен применить разработчик:
$pending"
    green "  Проверка пройдена"
}

finish_caches() {
    # Ровно те кеши, что стояли на сервере: настройки, маршруты, события, шаблоны.
    local what
    for what in config route event view; do art "$what:clear" >/dev/null 2>&1; done
    for what in config route event view; do art "$what:cache" >/dev/null || return 1; done
    local fpm
    fpm="$(systemctl list-units --type=service --state=running --no-legend 2>/dev/null | awk '{print $1}' | grep -E '^php[0-9.]+-fpm\.service$' | head -1)"
    [ -n "$fpm" ] && systemctl reload "$fpm"
    art queue:restart >/dev/null 2>&1 || true
    return 0
}

smoke() {
    local home admin api
    home="$(curl -s -o /dev/null -w '%{http_code}' --max-time 20 "$SITE_URL/")"
    admin="$(curl -s -o /dev/null -w '%{http_code}' --max-time 20 "$SITE_URL/admin/login")"
    api="$(curl -s -o /dev/null -w '%{http_code}' --max-time 20 -H 'Accept: application/json' "$SITE_URL/api/livsipro/orders")"
    echo "  главная: $home, вход в админку: $admin, дверь для livsipro: $api (401 или 503 — так и надо)"
    [ "$home" = "200" ] && [ "$admin" = "200" ] && { [ "$api" = "401" ] || [ "$api" = "503" ]; }
}

autoload_refresh() {
    # если composer собран со строгой картой классов — пересобрать её под новые/убранные файлы
    if grep -q 'setClassMapAuthoritative(true)' "$APP/vendor/composer/autoload_real.php" 2>/dev/null; then
        (cd "$APP" && runuser -u "$OWNER" -- composer dump-autoload -o --classmap-authoritative --no-scripts -q)
    fi
}

restore_files() {
    local dir="$1" file
    tar -xzf "$dir/files-before.tar.gz" -C "$APP" --same-owner
    while read -r file; do [ -n "$file" ] && rm -f "$APP/$file"; done < "$dir/added-files.txt"
    # пустые папки, оставшиеся от новых файлов (app/Delivery и т. п.)
    while read -r file; do
        d="$(dirname "$APP/$file")"
        while [ "$d" != "$APP" ] && rmdir "$d" 2>/dev/null; do d="$(dirname "$d")"; done
    done < "$dir/added-files.txt"
    autoload_refresh
    finish_caches
}

mail_note() {
    local m
    m="$(env_get MAIL_MAILER)"
    case "${m:-log}" in
        log|array) yellow "  ВНИМАНИЕ: почта сайта не настроена (MAIL_MAILER=${m:-log}) — рассылка откажется отправлять, пока не настроите почту." ;;
        *) echo "  почта сайта: $m (пробное письмо — админка → «Рассылки» → «Пробное письмо себе»)" ;;
    esac
}

scheduler_note() {
    if crontab -l -u "$OWNER" 2>/dev/null | grep -q 'schedule:run' || crontab -l 2>/dev/null | grep -q 'schedule:run' \
        || grep -rqs 'schedule:run' /etc/cron.d /etc/crontab || systemctl list-timers --all 2>/dev/null | grep -qi 'schedule'; then
        echo "  расписание сайта работает: пункты обновляются ночью, статусы — каждые 15 минут"
    else
        yellow "  ВНИМАНИЕ: не нашёл запуск расписания (schedule:run). Без него статусы служб сами не подтянутся."
        yellow "  Добавить: (crontab -l -u $OWNER; echo '* * * * * cd $APP && php artisan schedule:run >> /dev/null 2>&1') | crontab -u $OWNER -"
    fi
}

ask_secret() {   # ask_secret КЛЮЧ "что это"
    local key="$1" what="$2" now value
    now="$(env_get "$key")"
    printf '  %s%s: ' "$what" "${now:+ (уже есть — Enter, чтобы оставить)}"
    IFS= read -r -s value; echo
    value="$(printf '%s' "$value" | tr -d '\r' | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')"
    if [ -n "$value" ]; then env_set "$key" "$value"; echo "    записано ($key, ${#value} знаков)"; fi
}

case "$MODE" in
check)
    preflight
    echo; green "Можно ставить: bash $0"
    ;;

install)
    preflight
    if [ "$ALREADY" -eq 1 ]; then
        green "Обновление уже установлено."
        exit 0
    fi

    step "Бэкап"
    BK="$BACKUPS/delivery-$STAMP"
    mkdir -p "$BK"
    files=(); for entry in "${CHANGED[@]}"; do files+=("${entry#* }"); done
    gone_files=(); for entry in "${REMOVED[@]}"; do file="${entry#* }"; [ -e "$APP/$file" ] && gone_files+=("$file"); done
    tar -czf "$BK/files-before.tar.gz" -C "$APP" "${files[@]}" "${gone_files[@]}" "$MANIFEST" || die "не удалось сохранить файлы"
    : > "$BK/added-files.txt"
    for file in "${ADDED[@]}"; do [ -e "$APP/$file" ] || echo "$file" >> "$BK/added-files.txt"; done
    cp -p "$APP/.env" "$BK/env-before" && chmod 600 "$BK/env-before"
    DB="$(env_get DB_DATABASE)"
    if runuser -u postgres -- pg_dump "$DB" 2>"$BK/pg_dump.err" | gzip > "$BK/db-before.sql.gz" && [ -s "$BK/db-before.sql.gz" ] && [ ! -s "$BK/pg_dump.err" ]; then
        echo "  база: $BK/db-before.sql.gz ($(du -h "$BK/db-before.sql.gz" | cut -f1))"
    else
        die "не удалось сделать бэкап базы ($(head -c 300 "$BK/pg_dump.err")). Ничего не установлено."
    fi
    echo "  файлы: $BK/files-before.tar.gz"

    step "Кладу файлы"
    payload | tar -xzf - -C "$APP" --no-same-owner || die "не удалось распаковать файлы"
    for file in "${gone_files[@]}"; do rm -f "$APP/$file"; echo "  убран старый файл: $file"; done
    for file in "${ADDED[@]}" "${files[@]}"; do chown "$OWNER:$OWNER" "$APP/$file"; chmod 644 "$APP/$file"; done
    for file in "${ADDED[@]}"; do d="$(dirname "$APP/$file")"; while [ "$d" != "$APP" ]; do chown "$OWNER:$OWNER" "$d"; d="$(dirname "$d")"; done; done
    autoload_refresh
    # Папка лёгких копий фото должна быть доступна сайту на запись.
    mkdir -p "$APP/public/img/derived"
    if ! runuser -u "$OWNER" -- test -w "$APP/public/img/derived" || { [ -e "$APP/public/img/derived/uploads.json" ] && ! runuser -u "$OWNER" -- test -w "$APP/public/img/derived/uploads.json"; }; then
        chown -R "$OWNER:$OWNER" "$APP/public/img/derived" && echo "  папка копий фото public/img/derived отдана сайту на запись"
    fi
    # Ключ двери для livsipro: длинная случайная строка, создаётся один раз.
    if [ -z "$(env_get LIVSIPRO_API_TOKEN)" ]; then
        env_set LIVSIPRO_API_TOKEN "$(openssl rand -hex 32)"
        echo "  создан ключ связи с livsipro"
    fi
    echo "  готово"

    step "Скрипты и стили страницы"
    if grep -qF -e "$CSS_MARK" "$APP/public/build/$CUR_CSS"; then
        NEW_CSS="$CUR_CSS"; echo "  стили уже есть в $CUR_CSS"
    else
        tmpc="$(mktemp)"
        { cat "$APP/public/build/$CUR_CSS"; printf '\n%s\n' "$CSS_ADD"; } > "$tmpc"
        NEW_CSS="assets/app-$(md5sum "$tmpc" | cut -c1-8).css"
        install -o "$OWNER" -g "$OWNER" -m 644 "$tmpc" "$APP/public/build/$NEW_CSS"; rm -f "$tmpc"
        [ -e "$BK/css-added" ] || { echo "public/build/$NEW_CSS" >> "$BK/added-files.txt"; : > "$BK/css-added"; }
        echo "  стили: $CUR_CSS + «Настройки cookie» → $NEW_CSS"
    fi
    if ! manifest_set "$NEW_CSS" "$ASSET_JS" || [ "$(manifest_get resources/js/app.js)" != "$ASSET_JS" ]; then
        red "не удалось подключить новые скрипты — возвращаю файлы"
        restore_files "$BK"; die "установка отменена, файлы в прежнем виде. Бэкап: $BK"
    fi
    echo "  скрипты: $CUR_JS → $ASSET_JS"


    BL_BEFORE="$(bl_count)"
    DC_BEFORE="$(data_counts)"
    if [ "${#MIGRATIONS[@]}" -gt 0 ]; then
        step "Миграция"
        for m in "${MIGRATIONS[@]}"; do
            if ! art migrate --force --path="database/migrations/$m.php"; then
                red "миграция $m не прошла — возвращаю файлы"
                restore_files "$BK"; die "установка отменена, файлы в прежнем виде. Бэкап: $BK"
            fi
        done
    fi

    step "Кеш настроек, маршрутов и шаблонов, PHP-FPM, очередь"
    finish_caches || { red "не удалось обновить кеш — возвращаю файлы"; restore_files "$BK"; die "установка отменена. Бэкап: $BK"; }
    echo "  готово"

    step "Лёгкие копии фото (товары, отзывы, «Ты и LIVSI»)"
    raw_before="$(curl -s --max-time 20 "$SITE_URL/" | grep -o 'src="[^"]*/img/catalog/[^"]*\.\(png\|jpg\|jpeg\)"' | wc -l)"
    art images:optimize --dry-run 2>&1 | sed 's/^/  /'
    timeout 900 runuser -u "$OWNER" -- php "$APP/artisan" images:optimize 2>&1 | sed 's/^/  /'
    art view:clear >/dev/null 2>&1; art view:cache >/dev/null 2>&1

    step "Скидки с прошедшим сроком"
    art catalog:end-discounts 2>&1 | sed 's/^/  /'

    step "Аналитика"
    art analytics:token 2>&1 | sed 's/^/  /'

    step "Обновлённые страницы — Яндексу (IndexNow)"
    art seo:indexnow 2>&1 | sed 's/^/  /'

    step "Проверяю сайт"
    sleep 2
    page="$(curl -s --max-time 20 "$SITE_URL/")"
    js_on=0; css_on=0
    case "$page" in *"build/$ASSET_JS"*) js_on=1 ;; esac
    case "$page" in *"build/$NEW_CSS"*) css_on=1 ;; esac
    js_code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 20 "$SITE_URL/build/$ASSET_JS")"
    css_code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 20 "$SITE_URL/build/$NEW_CSS")"
    echo "  новые скрипты на странице: $([ $js_on -eq 1 ] && echo да || echo НЕТ), открываются: $js_code"
    echo "  стили на странице: $([ $css_on -eq 1 ] && echo да || echo НЕТ), открываются: $css_code"
    dlv="$(curl -s -o /dev/null -w '%{http_code}' --max-time 20 "$SITE_URL/admin/analytics/traffic")"
    echo "  «Аналитика сайта» в админке: $dlv (302 — просит войти, так и надо)"
    con="$(curl -s -o /dev/null -w '%{http_code}' --max-time 20 "$SITE_URL/admin/analytics/connection")"
    echo "  «Подключение» в админке: $con (302 — просит войти, так и надо)"
    gate="$(curl -s -o /dev/null -w '%{http_code}' --max-time 20 "$SITE_URL/admin/analytics/yandex/connect")"
    echo "  кнопка «Подключить Яндекс» без входа: $gate (403 — так и надо)"
    case "$page" in *'data-cookie-settings'*) cs=1 ;; *) cs=0 ;; esac
    echo "  «Настройки cookie» в подвале: $([ $cs -eq 1 ] && echo да || echo НЕТ)"
    case "$page" in *'mc.yandex.ru'*) echo "  счётчик Метрики на странице: есть (ждёт согласия посетителя)" ;; *) echo "  счётчик Метрики: ещё не выбран — «Аналитика сайта» → «Подключение»" ;; esac
    case "$page" in *'yandex-verification'*) echo "  метатег Вебмастера: есть" ;; *) echo "  метатег Вебмастера: нет (права и так подтверждены записью DNS)" ;; esac
    hook="$(curl -s -o /dev/null -w '%{http_code}' --max-time 20 -X POST -H 'Content-Type: text/plain' --data 'check' "$SITE_URL/webhooks/tochka")"
    echo "  адрес для уведомлений Точки: $hook (200 — так и надо)"
    feed="$(curl -s --max-time 30 "$SITE_URL/yml.xml" | grep -c '<offer ')"
    echo "  фид товаров /yml.xml: предложений ${feed:-0}"
    rob="$(curl -s --max-time 20 "$SITE_URL/robots.txt" | grep -m1 '^Sitemap:')"
    echo "  robots.txt: ${rob:-НЕТ строки Sitemap — пришлите этот вывод}"
    # Главное: сервер не закрывает сайт от поисковиков (так в октябре пропал весь сайт).
    xrt="$(curl -s -o /dev/null -D - --max-time 20 -A 'Mozilla/5.0 (compatible; YandexBot/3.0)' "$SITE_URL/" | tr -d '\r' | grep -i '^x-robots-tag:' | head -1)"
    case "$(printf '%s' "$xrt" | tr 'A-Z' 'a-z')" in
        *noindex*|*none*) red "  ВНИМАНИЕ: сервер отдаёт «$xrt» — сайт закрыт для поисковиков! Это настройка nginx, не сайта:"
                          red "    grep -rn 'X-Robots-Tag' /etc/nginx/   — найти строку и закомментировать (#), потом nginx -t && systemctl reload nginx" ;;
        *) echo "  заголовок X-Robots-Tag с noindex: нет — сайт открыт для поисковиков" ;;
    esac
    fav="$(curl -s -o /dev/null -w '%{http_code} %{size_download}' --max-time 20 "$SITE_URL/favicon.ico")"
    fsvg="$(curl -s -o /dev/null -w '%{http_code}' --max-time 20 "$SITE_URL/favicon.svg")"
    f120="$(curl -s -o /dev/null -w '%{http_code}' --max-time 20 "$SITE_URL/favicon-120.png")"
    ftouch="$(curl -s -o /dev/null -w '%{http_code}' --max-time 20 "$SITE_URL/apple-touch-icon.png")"
    echo "  значок: favicon.ico ${fav} байт, favicon.svg $fsvg, 120×120 $f120, для iPhone $ftouch (всё 200, ico больше 1000 байт — так и надо)"
    badloc="$(curl -s --max-time 20 "$SITE_URL/sitemap.xml" | grep -o '<loc>[^<]*' | grep -cE '%|[[:space:]]')"
    echo "  адресов с пробелами и кириллицей в карте сайта: $badloc (0 — так и надо)"
    case "$page" in *'favicon.svg'*) echo "  значок на страницах: есть" ;; *) red "  значка на страницах нет — пришлите этот вывод" ;; esac
    oldmap="$(curl -s -o /dev/null -w '%{http_code}' --max-time 20 "$SITE_URL/sitemap.3972363.xml.gz")"
    echo "  старая карта сайта sitemap.3972363.xml.gz: $oldmap (200 — отвечает новой картой, так и надо)"
    # 18.3: фильтры каталога закрыты от индекса, линейка склеена со своей страницей
    fnoi="$(curl -s --max-time 20 "$SITE_URL/catalog?tab=new" | grep -c 'name="robots" content="noindex, follow"')"
    echo "  «Новинки» (/catalog?tab=new) закрыты от индекса: $([ "$fnoi" -ge 1 ] && echo да || echo НЕТ)"
    fcan="$(curl -s --max-time 20 "$SITE_URL/catalog?line=fresh" | grep -o '<link rel="canonical" href="[^"]*"' | head -1 | sed 's/.*href="//; s/"$//')"
    echo "  /catalog?line=fresh склеен с: ${fcan:-НЕТ canonical} (ждём $SITE_URL/line/fresh)"
    cnoi="$(curl -s --max-time 20 "$SITE_URL/catalog" | grep -c 'name="robots" content="noindex')"
    echo "  сам каталог /catalog открыт для индекса: $([ "$cnoi" -eq 0 ] && echo да || echo НЕТ)"
    pdesc="$(curl -s --max-time 20 "$SITE_URL/line/pro-manicure-pedicure" | grep -o '<meta name="description" content="[^"]*"' | head -1 | sed 's/.*content="//; s/"$//')"
    echo "  описание PRO MANICURE / PEDICURE: ${pdesc:-ПУСТО}"
    for old in skrab-dlya-tela multipenka-dlya-ruk-i-stop krem-dlya-ruk-i-stop-25-urea keratoliticheskiy-gel-dlya-stop parfyumirovannyy-mist-dlya-tela nabor-chistota-i-myagkost; do
        echo "  старый адрес /product/$old: $(curl -s -o /dev/null -w '%{http_code} → %{redirect_url}' --max-time 20 "$SITE_URL/product/$old")"
    done
    BL_AFTER="$(bl_count)"
    echo "  «Битые ссылки» (всего / ждут решения): было ${BL_BEFORE:-?}, стало ${BL_AFTER:-?}"
    art tinker --execute 'foreach (\App\Filament\Resources\MissingPages\MissingPageResource::open()->orderByDesc("hits")->limit(20)->get(["path","hits","bot_hits"]) as $m) { echo "LEFT ".$m->path." (заходов ".$m->hits.", роботы ".$m->bot_hits.")\n"; }' 2>/dev/null | grep '^LEFT ' | sed 's/^LEFT /    осталось: /'
    # 18.4: бренд в разметке главной
    ld="$(printf '%s' "$page" | grep -o '<script type="application/ld+json">[^<]*' | head -1)"
    case "$ld" in *'"Ливси Профессионал"'*'"areaServed"'*'"Казахстан"'*) brand=1 ;; *) brand=0 ;; esac
    case "$ld" in *'"inLanguage":"ru",'*) lang=1 ;; *) lang=0 ;; esac
    echo "  бренд в разметке главной (написания, Россия и Казахстан): $([ $brand -eq 1 ] && echo да || echo НЕТ), язык ru: $([ $lang -eq 1 ] && echo да || echo НЕТ)"
    case "$page" in *'<title>LIVSI (Ливси) — официальный интернет-магазин'*) cyr=1 ;; *) cyr=0 ;; esac
    echo "  «Ливси» в заголовке главной: $([ $cyr -eq 1 ] && echo да || echo НЕТ)"
    # 18.6: умный поиск, срок годности, заголовки, адрес второго миста
    q_urea="$(curl -s --max-time 20 "$SITE_URL/catalog?q=%D0%BC%D0%BE%D1%87%D0%B5%D0%B2%D0%B8%D0%BD%D0%B0" | grep -o '/product/[a-z0-9-]*' | sort -u | wc -l)"
    q_heel="$(curl -s --max-time 20 "$SITE_URL/catalog?q=%D0%BF%D1%8F%D1%82%D0%BA%D0%B8" | grep -o '/product/[a-z0-9-]*' | sort -u | wc -l)"
    q_layout="$(curl -s --max-time 20 "$SITE_URL/catalog?q=rhtv" | grep -o '/product/[a-z0-9-]*' | sort -u | wc -l)"
    echo "  поиск: «мочевина» — товаров $q_urea, «пятки» — $q_heel, «rhtv» (крем в английской раскладке) — $q_layout"
    # 20: всё в «Товарах», старая цена, лёгкие фото
    raw_after="$(curl -s --max-time 20 "$SITE_URL/" | grep -o 'src="[^"]*/img/catalog/[^"]*\.\(png\|jpg\|jpeg\)"' | wc -l)"
    echo "  тяжёлых исходников фото на главной: было ${raw_before:-?}, стало ${raw_after:-?}"
    home_kb="$(curl -s --max-time 30 "$SITE_URL/" | grep -o '/img/derived/[^" ,]*\.webp' | sort -u | head -5 | while read -r u; do curl -s -o /dev/null -w '%{size_download}\n' --max-time 20 "$SITE_URL$u"; done | awk '{s+=$1} END {printf "%d", s/1024}')"
    echo "  первые 5 WebP-копий на главной весят вместе: ${home_kb:-?} КБ"
    old_pages="$(curl -s -o /dev/null -w '%{http_code}' --max-time 20 "$SITE_URL/admin/catalog/prices")"
    echo "  старая страница «Цены» убрана: $old_pages (404 — так и надо)"
    sched="$(art schedule:list 2>/dev/null | grep -cE 'catalog:end-discounts|images:optimize')"
    echo "  в расписании «снять скидки» и «сжать фото»: $sched из 2"
    # 19: новый «Каталог» в админке
    DC_AFTER="$(data_counts)"
    echo "  данные каталога (товары/артикулы/фото/квоты/выделено/сумма цен): было ${DC_BEFORE:-?}, стало ${DC_AFTER:-?}"
    mig="$(art migrate:status 2>/dev/null | grep -c '2026_12_09_140000_product_variant_discounts.*Ran')"
    echo "  миграция скидок применена: $([ "$mig" -ge 1 ] && echo да || echo НЕТ)"
    a_prod="$(curl -s -o /dev/null -w '%{http_code}' --max-time 20 "$SITE_URL/admin/products")"
    a_create="$(curl -s -o /dev/null -w '%{http_code}' --max-time 20 "$SITE_URL/admin/products/create")"
    echo "  «Товары» и «Новый товар» в админке: $a_prod, $a_create (302 — просит войти, так и надо)"
    cat_n="$(curl -s --max-time 20 "$SITE_URL/catalog" | grep -o '/product/[a-z0-9-]*' | sort -u | wc -l)"
    echo "  товаров в каталоге на сайте: $cat_n"
    echo "  первые в каталоге (по приоритету): $(curl -s --max-time 20 "$SITE_URL/catalog" | grep -o '/product/[a-z0-9-]*' | awk '!seen[$0]++' | head -3 | sed 's#/product/##' | tr '\n' ' ')"
    echo "  «мочевина», первые три: $(curl -s --max-time 20 "$SITE_URL/catalog?q=%D0%BC%D0%BE%D1%87%D0%B5%D0%B2%D0%B8%D0%BD%D0%B0" | grep -o '/product/[a-z0-9-]*' | awk '!seen[$0]++' | head -3 | sed 's#/product/##' | tr '\n' ' ')"
    shelf_bad=0
    for p in $(curl -s --max-time 20 "$SITE_URL/sitemap.xml" | grep -o '<loc>[^<]*/product/[^<]*' | sed 's/<loc>//'); do
        curl -s --max-time 20 "$p" | grep -q '36 месяца<' && shelf_bad=$((shelf_bad + 1))
    done
    echo "  товаров с «36 месяца»: $shelf_bad (0 — так и надо)"
    partners_h="$(curl -s --max-time 20 "$SITE_URL/partners" | grep -c 'Станьте <br>партнёром')"
    echo "  пробелы в заголовках: $([ "$partners_h" -ge 1 ] && echo да || echo НЕТ)"
    mist2="$(curl -s -o /dev/null -w '%{http_code} → %{redirect_url}' --max-time 20 "$SITE_URL/product/mist-dlya-tela-i-volos-2")"
    echo "  старый адрес второго миста: $mist2"
    echo "  официальные страницы бренда в разметке:"
    printf '%s' "$ld" | grep -o '"sameAs":\[[^]]*\]' | sed 's/"sameAs":\[//; s/\]$//' | tr ',' '\n' | sed 's/^/    /'
    bl="$(curl -s -o /dev/null -w '%{http_code}' --max-time 20 "$SITE_URL/admin/analytics/broken-links")"
    rd="$(curl -s -o /dev/null -w '%{http_code}' --max-time 20 "$SITE_URL/admin/analytics/redirects")"
    echo "  «Битые ссылки» и «Переадресации» в админке: $bl, $rd (302 — просит войти, так и надо)"
    host="${SITE_URL#*://}"; host="${host%%/*}"
    case "$host" in www.*) alt="${host#www.}" ;; *) alt="www.$host" ;; esac
    mirror="$(curl -s -o /dev/null -w '%{http_code} → %{redirect_url}' --max-time 15 "https://$alt/" 2>/dev/null)"
    echo "  второй адрес https://$alt/: ${mirror:-не открывается} (301 → $SITE_URL/ — так и надо)"
    if ! smoke || [ "$js_on" -ne 1 ] || [ "$css_on" -ne 1 ] || [ "$js_code" != "200" ] || [ "$css_code" != "200" ] \
        || [ "$dlv" != "302" ] || [ "$con" != "302" ] || [ "$gate" != "403" ] || [ "$cs" -ne 1 ] || [ "$hook" != "200" ] \
        || [ "$bl" != "302" ] || [ "$rd" != "302" ] \
        || [ "$fnoi" -lt 1 ] || [ "$fcan" != "$SITE_URL/line/fresh" ] || [ "$cnoi" -ne 0 ] || [ "${#pdesc}" -lt 40 ] \
        || [ "$brand" -ne 1 ] || [ "$lang" -ne 1 ] || [ "$cyr" -ne 1 ] \
        || [ "$q_urea" -lt 1 ] || [ "$q_layout" -lt 1 ] || [ "$shelf_bad" -ne 0 ] || [ "$partners_h" -lt 1 ] \
        || [ -z "$DC_BEFORE" ] || [ "$DC_BEFORE" != "$DC_AFTER" ] || [ "$mig" -lt 1 ] \
        || [ "$a_prod" != "302" ] || [ "$a_create" != "302" ] || [ "$old_pages" != "404" ] || [ "$cat_n" -lt 1 ] \
        || [ "${fav%% *}" != "200" ] || [ "${fav##* }" -lt 1000 ] || [ "$fsvg" != "200" ] || [ "$f120" != "200" ] \
        || ! art delivery:mode >/dev/null 2>&1 || ! art analytics:token >/dev/null 2>&1 || ! art seo:weekly --print >/dev/null 2>&1; then
        red "сайт отвечает не так — возвращаю файлы"
        restore_files "$BK"
        smoke || true
        die "установка отменена, файлы возвращены. Бэкап: $BK"
    fi
    scheduler_note

    echo
    green "ГОТОВО. Обновление 20: цена, скидка и остаток — в «Товарах»; лёгкие фото на сайте."
    echo "Бэкап: $BK"
    echo "Админка → «Каталог» → «Товары»: «Массовое редактирование» — цена, скидка (% или ₽) и остаток прямо в списке."
    echo "На сайте и в админке обновите кеш браузера: Cmd+Shift+R."
    ;;

chek)
    n="${2:-}"
    [ -n "$n" ] || die "так: bash $0 chek LV-123456  (номер заказа с сайта)"
    art receipts:sync --show="$n" || true
    ;;

keys)
    step "Ключи служб доставки"
    echo "  Ввод скрыт — так и должно быть. Вставили, нажали Enter. Пусто + Enter — пропустить."
    env_backup
    echo; echo "  СДЭК (личный кабинет → Интеграция → ключ):"
    ask_secret CDEK_CLIENT_ID "Account"
    ask_secret CDEK_CLIENT_SECRET "Secure password"
    echo; echo "  Яндекс Доставка (кабинет → Интеграция → токен):"
    ask_secret YANDEX_DELIVERY_TOKEN "OAuth-токен"
    echo; echo "  Ozon Доставка для бизнеса (кабинет Ozon Доставки → частные приложения → ключик):"
    ask_secret OZON_APP_CLIENT_ID "client_id приложения"
    ask_secret OZON_APP_CLIENT_SECRET "client_secret приложения"
    [ -n "$(env_get LIVSIPRO_API_TOKEN)" ] || env_set LIVSIPRO_API_TOKEN "$(openssl rand -hex 32)"
    art config:cache >/dev/null || die "настройки не применились — верните копию: cp $BACKUPS/env-$STAMP $APP/.env"

    for p in cdek yataxi ozondel; do echo; art delivery:check "$p" || true; done
    echo
    green "Ключи записаны. Службы всё ещё на ApiShip — ничего не переключено."
    echo "Дальше:"
    echo "  1) выбрать пункт сдачи посылок из списков выше:"
    echo "       bash $0 sdacha cdek КОД      bash $0 sdacha yandex КОД"
    echo "  2) или всё то же — в админке сайта: «Интеграции доставки»"
    echo "  3) переключить службу: bash $0 switch cdek direct"
    ;;

sdacha)
    p="$(provider_of "${2:-}")"; code="${3:-}"
    [ -n "$p" ] && [ -n "$code" ] || die "так: bash $0 sdacha cdek КОД  (yandex — номер пункта, ozon — ID метода отгрузки)"
    art delivery:check "$p" --origin="$code" || die "пункт не сохранён"
    ;;

switch)
    p="$(provider_of "${2:-}")"; to="${3:-}"
    [ -n "$p" ] && { [ "$to" = "direct" ] || [ "$to" = "apiship" ]; } || die "так: bash $0 switch cdek direct  (службы: cdek, yandex, ozon; direct или apiship)"
    key="$(env_key_of "$p")"
    if [ "$to" = "direct" ]; then
        step "Загружаю пункты выдачи службы (бывает несколько минут)"
        art delivery:points "$p" || die "пункты не загрузились — служба остаётся как была"
        step "Проверка перед переключением"
        out="$(art delivery:check "$p" 2>&1)"; echo "$out"
        if [ "$p" != "ozondel" ] && echo "$out" | grep -q 'пункт сдачи в настройках: не выбран'; then
            die "не выбран пункт сдачи посылок: bash $0 sdacha ${2} КОД"
        fi
        if [ "$p" = "ozondel" ] && echo "$out" | grep -q 'метод отгрузки в настройках: не выбран'; then
            die "не указан метод отгрузки Ozon: админка → «Интеграции доставки»"
        fi
    fi
    art delivery:mode "$p" "$to" || die "не переключилось"
    smoke || yellow "  сайт ответил не так, как ждали — проверьте оформление заказа"
    green "Готово. Откат: bash $0 switch ${2} $([ "$to" = direct ] && echo apiship || echo direct). То же можно в админке: «Интеграции доставки»."
    ;;

status)
    step "Как работают службы"
    art delivery:mode
    [ -n "$(env_get LIVSIPRO_API_TOKEN)" ] && echo "  ключ связи с livsipro: есть" || echo "  ключ связи с livsipro: нет"
    if art list --raw 2>/dev/null | grep -q '^receipts:sync'; then
        echo "  вторые чеки и возвраты: установлены (включение — «Настройки сайта» → «Налоги и чеки»)"
    fi
    if art list --raw 2>/dev/null | grep -q '^mailings:send'; then
        echo "  клиенты, промокоды, рассылки: установлены"
    fi
    scheduler_note
    mail_note
    ;;

rollback)
    BK="$(ls -d "$BACKUPS"/delivery-* 2>/dev/null | sort | tail -1)"
    [ -n "$BK" ] || die "бэкапов delivery-* не найдено"
    step "Возвращаю файлы из $BK"
    restore_files "$BK"
    smoke || true
    green "Файлы возвращены к состоянию обновления 19 (колонки скидки в базе остаются — старому коду они не мешают; цены со скидкой остаются как есть)."
    ;;

*)
    die "неизвестный режим: $MODE (check | install | chek | keys | sdacha | switch | status | rollback)"
    ;;
esac
exit 0
__PAYLOAD_BELOW__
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
