#!/bin/bash
# =====================================================================
#  LIVSI · обновление 19 — новый «Каталог» в админке (ТЗ LIVSI_TZ_admin):
#   — «Товары»: список из 5 колонок (фото, название, артикул, линейка, «Изменить»),
#     редактор на отдельной странице: фото слева, данные справа, «Сохранить» внизу;
#     сохранение сразу публикует товар; набор — в нескольких линейках;
#     приоритет на сайте, срок годности числом лет, 3 рекомендации по артикулу;
#   — «Цены» и «Остатки»: список артикулов, «Редактировать» → правка многих строк сразу;
#   — без цены товар виден, но купить нельзя.
#  Ставится поверх обновления 18.7. Запускать от root.
#
#    bash install_catalog19.sh check        — только проверка, ничего не меняет
#    bash install_catalog19.sh              — установка (с бэкапом файлов и базы)
#    bash install_catalog19.sh rollback     — вернуть файлы из последнего бэкапа
# =====================================================================
set -uo pipefail

APP=/var/www/livsi
BACKUPS=/root/livsi-backups
MIGRATIONS=(2026_12_09_100000_catalog_admin_extra_lines_and_shelf_life_years)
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

# Файлы, которые правка меняет, и их md5 сейчас на сервере (обновление 18.7, без учёта CRLF)
CHANGED=(
  "8e0ecfb8ab1bf8889742f7b408436ad7 app/Filament/Resources/Products/Pages/CreateProduct.php"
  "332055494fe003d9ff94695baa6f4d4b app/Filament/Resources/Products/Pages/EditProduct.php"
  "aa04851a279dcf405b70f30d4cd62d6b app/Filament/Resources/Products/ProductResource.php"
  "ddddcb4be97912e764ab4cc8236c7e07 app/Filament/Resources/Products/Schemas/ProductForm.php"
  "d757fc2632810d0313bb693e450c17c9 app/Filament/Resources/Products/Tables/ProductsTable.php"
  "b03c3f7be6702ef88d8fb3e002acce5e app/Http/Controllers/HomeController.php"
  "bf4af6d3bb7151ef9d1aae021db96968 app/Http/Controllers/LineController.php"
  "88a851e6f374b9309896cff75519cc51 app/Http/Controllers/YmlFeedController.php"
  "e775e5488c9b452eeba8911e7bd4881f app/Models/Product.php"
  "24abe796966fb32e012d9680723033bb app/Models/ProductVariant.php"
  "28ad85203414976c7952bbfcbbace880 app/Services/CatalogQuery.php"
  "a82dd1710c34d1034b3d44eb4e6ef825 resources/views/catalog/show.blade.php"
  "661bd953960e753e2568600b042627f5 resources/views/filament/forms/product-recommendation-option.blade.php"
  "55b68ca136c757c75bba44ed7975abaf tests/Feature/AdminSaveTest.php"
)
# Новые файлы правки (скрипты страницы те же, что в 18.2, — для проверки, что они на месте)
ADDED=(
  "public/build/assets/app-VrEkeHjb.js"
  "app/Filament/Pages/Catalog/CatalogGridPage.php"
  "app/Filament/Pages/Catalog/CatalogPrices.php"
  "app/Filament/Pages/Catalog/CatalogStock.php"
  "app/Filament/Resources/Products/Pages/Concerns/SavesProductEditor.php"
  "database/migrations/2026_12_09_100000_catalog_admin_extra_lines_and_shelf_life_years.php"
  "resources/views/filament/catalog/grid.blade.php"
  "resources/views/filament/products/editor-styles.blade.php"
  "resources/views/filament/products/main-photo.blade.php"
  "tests/Feature/CatalogAdminTest.php"
)
# Файлы, которые правка убирает, и их md5 сейчас на сервере
REMOVED=(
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
    art tinker --execute 'echo "NOPRICE=".\App\Models\ProductVariant::where("price","<=",0)->count()."\n"; echo "HIDDEN=".\App\Models\Product::where("is_active",false)->count()."\n"; echo "MULTI=".\App\Models\Product::has("variants",">",1)->count()."\n"; echo "NOVAR=".\App\Models\Product::doesntHave("variants")->count()."\n";' 2>/dev/null | grep -E '^(NOPRICE|HIDDEN|MULTI|NOVAR)='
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
    [ "$bad" -eq 0 ] || die "файлы на сервере не такие, как после обновления 18.7. Если 18.7 ещё не ставили — сначала поставьте его (install_delivery18_7.sh), потом это. Иначе их поменял разработчик: ничего не тронуто, пришлите этот вывод — пересоберу правку."
    local notes
    notes="$(catalog_notes)"
    echo "  каталог сейчас: товаров и артикулов — $(data_counts | cut -d/ -f1-2 | tr / ' и ')"
    echo "  артикулов без цены (купить нельзя): $(printf '%s\n' "$notes" | grep '^NOPRICE=' | cut -d= -f2)"
    echo "  скрытых товаров (после «Сохранить» в новом редакторе появятся на сайте): $(printf '%s\n' "$notes" | grep '^HIDDEN=' | cut -d= -f2)"
    echo "  товаров с несколькими артикулами: $(printf '%s\n' "$notes" | grep '^MULTI=' | cut -d= -f2), без артикула: $(printf '%s\n' "$notes" | grep '^NOVAR=' | cut -d= -f2)"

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
    # 19: новый «Каталог» в админке
    DC_AFTER="$(data_counts)"
    echo "  данные каталога (товары/артикулы/фото/квоты/выделено/сумма цен): было ${DC_BEFORE:-?}, стало ${DC_AFTER:-?}"
    mig="$(art migrate:status 2>/dev/null | grep -c '2026_12_09_100000_catalog_admin_extra_lines_and_shelf_life_years.*Ran')"
    echo "  миграция каталога применена: $([ "$mig" -ge 1 ] && echo да || echo НЕТ)"
    a_prod="$(curl -s -o /dev/null -w '%{http_code}' --max-time 20 "$SITE_URL/admin/products")"
    a_price="$(curl -s -o /dev/null -w '%{http_code}' --max-time 20 "$SITE_URL/admin/catalog/prices")"
    a_stock="$(curl -s -o /dev/null -w '%{http_code}' --max-time 20 "$SITE_URL/admin/catalog/stock")"
    echo "  «Товары», «Цены», «Остатки» в админке: $a_prod, $a_price, $a_stock (302 — просит войти, так и надо)"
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
        || [ "$a_prod" != "302" ] || [ "$a_price" != "302" ] || [ "$a_stock" != "302" ] || [ "$cat_n" -lt 1 ] \
        || [ "${fav%% *}" != "200" ] || [ "${fav##* }" -lt 1000 ] || [ "$fsvg" != "200" ] || [ "$f120" != "200" ] \
        || ! art delivery:mode >/dev/null 2>&1 || ! art analytics:token >/dev/null 2>&1 || ! art seo:weekly --print >/dev/null 2>&1; then
        red "сайт отвечает не так — возвращаю файлы"
        restore_files "$BK"
        smoke || true
        die "установка отменена, файлы возвращены. Бэкап: $BK"
    fi
    scheduler_note

    echo
    green "ГОТОВО. Обновление 19: «Каталог» в админке — «Товары», «Цены», «Остатки»."
    echo "Бэкап: $BK"
    echo "Админка → «Каталог»: «Товары» (редактор), «Цены», «Остатки». «Сохранить» в редакторе сразу публикует товар."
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
    green "Файлы возвращены к состоянию обновления 18.7 (новая таблица линеек набора и колонка срока годности в базе остаются — старому коду они не мешают)."
    ;;

*)
    die "неизвестный режим: $MODE (check | install | chek | keys | sdacha | switch | status | rollback)"
    ;;
esac
exit 0
__PAYLOAD_BELOW__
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
Ha3R3oHPxcHPwc/Bz8HPwc+z+fl/ETRZ+gBwAwA=
