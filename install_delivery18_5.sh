#!/bin/bash
# =====================================================================
#  LIVSI · обновление 18.5 — «Ливси» кириллицей и Казахстан:
#   — заголовок главной «LIVSI (Ливси) — официальный интернет-магазин…», в описании
#     «косметика Ливси»; каталог — «Каталог косметики LIVSI (Ливси)…» — для запросов
#     «ливси», «ливси косметика»;
#   — в официальные страницы бренда добавлены livsiprom.kz, Instagram @livsi_kz и
#     бренд в Золотом Яблоке (Казахстан) — Instagram, только если поле было пустым.
#  Ставится поверх обновления 18.4. Запускать от root.
#
#    bash install_delivery18_5.sh check        — только проверка, ничего не меняет
#    bash install_delivery18_5.sh              — установка (с бэкапом)
#    bash install_delivery18_5.sh rollback     — вернуть файлы из последнего бэкапа
# =====================================================================
set -uo pipefail

APP=/var/www/livsi
BACKUPS=/root/livsi-backups
MIGRATIONS=(2026_12_08_200000_brand_pages_kazakhstan)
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

# Файлы, которые правка меняет, и их md5 сейчас на сервере (обновление 18.4, без учёта CRLF)
CHANGED=(
  "f997bc6959b6f7c9c68028c35d23df75 resources/views/home.blade.php"
  "06d36a04e52ab428adafec172b59325b resources/views/catalog/index.blade.php"
  "66efb176f433982f02e39bd8dce82dc6 tests/Feature/SeoTest.php"
  "ef0d2d0d360f228db91c0deb7b36532a tests/Feature/SeoCleanupTest.php"
  "2be7f086d8321a40c5d9bb1ad90e84b3 tests/Feature/SeoBrandTest.php"
)
# Новые файлы правки (скрипты страницы те же, что в 18.2, — для проверки, что они на месте)
ADDED=(
  "database/migrations/2026_12_08_200000_brand_pages_kazakhstan.php"
  "public/build/assets/app-VrEkeHjb.js"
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
    [ "$bad" -eq 0 ] || die "файлы на сервере не такие, как после обновления 18.4. Если 18.4 ещё не ставили — сначала поставьте его (install_delivery18_4.sh), потом это. Иначе их поменял разработчик: ничего не тронуто, пришлите этот вывод — пересоберу правку."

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
        || [ "${fav%% *}" != "200" ] || [ "${fav##* }" -lt 1000 ] || [ "$fsvg" != "200" ] || [ "$f120" != "200" ] \
        || ! art delivery:mode >/dev/null 2>&1 || ! art analytics:token >/dev/null 2>&1 || ! art seo:weekly --print >/dev/null 2>&1; then
        red "сайт отвечает не так — возвращаю файлы"
        restore_files "$BK"
        smoke || true
        die "установка отменена, файлы возвращены. Бэкап: $BK"
    fi
    scheduler_note

    echo
    green "ГОТОВО. Обновление 18.5: «Ливси» в заголовках, казахстанские страницы бренда в разметке."
    echo "Бэкап: $BK"
    echo "Ссылки на страницы бренда (VK, Telegram, Instagram, Kaspi, другие) — в админке: «Настройки сайта» → «Поиск: Яндекс и официальные страницы бренда»."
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
    green "Файлы возвращены к состоянию обновления 18.4 (ссылки на livsiprom.kz, @livsi_kz и Золотое Яблоко в настройках остаются)."
    ;;

*)
    die "неизвестный режим: $MODE (check | install | chek | keys | sdacha | switch | status | rollback)"
    ;;
esac
exit 0
__PAYLOAD_BELOW__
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
aAEA
