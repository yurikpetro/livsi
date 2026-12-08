#!/bin/bash
# =====================================================================
#  LIVSI · обновление 18.7 — порядок в поиске:
#   — сначала товары, у которых слово есть в названии или подзаголовке, потом те,
#     где оно нашлось только в составе («мочевина»: сначала кремы с мочевиной,
#     потом пенки, где в составе Hydroxyethyl Urea).
#  Ставится поверх обновления 18.6. Запускать от root.
#
#    bash install_delivery18_7.sh check        — только проверка, ничего не меняет
#    bash install_delivery18_7.sh              — установка (с бэкапом)
#    bash install_delivery18_7.sh rollback     — вернуть файлы из последнего бэкапа
# =====================================================================
set -uo pipefail

APP=/var/www/livsi
BACKUPS=/root/livsi-backups
MIGRATIONS=()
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

# Файлы, которые правка меняет, и их md5 сейчас на сервере (обновление 18.6, без учёта CRLF)
CHANGED=(
  "ca8d5e8098cba0317206a47d2cd6f7ff app/Services/CatalogQuery.php"
  "7284a11af9f5de08a4dae792c074f1d0 tests/Feature/SmartSearchAndContactsTest.php"
)
# Новые файлы правки (скрипты страницы те же, что в 18.2, — для проверки, что они на месте)
ADDED=(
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
    [ "$bad" -eq 0 ] || die "файлы на сервере не такие, как после обновления 18.6. Если 18.6 ещё не ставили — сначала поставьте его (install_delivery18_6.sh), потом это. Иначе их поменял разработчик: ничего не тронуто, пришлите этот вывод — пересоберу правку."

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
    # 18.6: умный поиск, срок годности, заголовки, адрес второго миста
    q_urea="$(curl -s --max-time 20 "$SITE_URL/catalog?q=%D0%BC%D0%BE%D1%87%D0%B5%D0%B2%D0%B8%D0%BD%D0%B0" | grep -o '/product/[a-z0-9-]*' | sort -u | wc -l)"
    q_heel="$(curl -s --max-time 20 "$SITE_URL/catalog?q=%D0%BF%D1%8F%D1%82%D0%BA%D0%B8" | grep -o '/product/[a-z0-9-]*' | sort -u | wc -l)"
    q_layout="$(curl -s --max-time 20 "$SITE_URL/catalog?q=rhtv" | grep -o '/product/[a-z0-9-]*' | sort -u | wc -l)"
    echo "  поиск: «мочевина» — товаров $q_urea, «пятки» — $q_heel, «rhtv» (крем в английской раскладке) — $q_layout"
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
        || [ "${fav%% *}" != "200" ] || [ "${fav##* }" -lt 1000 ] || [ "$fsvg" != "200" ] || [ "$f120" != "200" ] \
        || ! art delivery:mode >/dev/null 2>&1 || ! art analytics:token >/dev/null 2>&1 || ! art seo:weekly --print >/dev/null 2>&1; then
        red "сайт отвечает не так — возвращаю файлы"
        restore_files "$BK"
        smoke || true
        die "установка отменена, файлы возвращены. Бэкап: $BK"
    fi
    scheduler_note

    echo
    green "ГОТОВО. Обновление 18.7: в поиске сначала товары со словом в названии и подзаголовке."
    echo "Бэкап: $BK"
    echo "Телефон и соцсети — в админке: «Настройки сайта» → «Контакты и соцсети на сайте». Что заполните, появится в подвале и на «Контактах»."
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
    green "Файлы возвращены к состоянию обновления 18.6."
    ;;

*)
    die "неизвестный режим: $MODE (check | install | chek | keys | sdacha | switch | status | rollback)"
    ;;
esac
exit 0
__PAYLOAD_BELOW__
H4sIAOwtGGsC/+19e3cb13Vv/vangBCVxFgD8KE3aIilKcpSo1dE2YlLMdAQGBJjAhgIA/BhEl2y
nCbtTZrUadZqV25vc9Oue/tHV9eVZcuRJUtey5+A/Ar5JPe393nMmRcAOrLbeyssWwRmzvvss997
n9JUaepPbzo7l12n7na/8418psUn6+/09MlT4Xd6PjM9OzP7ndzOd76FTz/oOV10/53/mp/Zc7lW
z2u5lZmz58+cPXXm7PSp0pnpsyfPz5x77TuvPv/ff0pTTqcztex2t7yaG0wtOj2n6W98v+92d0ud
Ruelnf8zp05lnP+Ts7Mnz3xn5vTJ6TPTs2fOzs7g/J8+dfL0d3LT3+b57/p+b1i5Ue//H/28MY9d
fu21ttNyg45Tc3MLnc4dBQ5zr73WD8Sja37dbQZ3bnb9er/Wm8t4ftVru1nv3nG6ntNOqdrvdvwg
We22E2yGD5f7nY7f7d1Zbjnd3rLrdGuN5Mvb7o5s/0qz2W95bafn3ln0272uU+sFdy4CuNecwL2z
1PTv9d12786bfa8Jspeoc7nX69y55aJQkGxQ9bboN5turef5bazT1Ouvv5Z7PXfwu4OPD14c3j94
evAwd/D7g4cHX+LHi8MP6CeeHT7Ao2cHLw4+oQdfHrzIHT44vH/40cEXuYPnB4+5xqODJyj/5OCL
w5/RY1Q+/CW+FOp+LZiaPlMMan7HLW7Nllr13Ff/etIqc8fPUINa+Jy7/sP9X6Pmwad49DDH/6Dn
F2j64eF9mx+gK/x7+FNUeY6qj3MHT8SAP+Wnsokv8JIG+6KIZvGP+o3RldAt9/yrg+eHH9I0qAXR
54uDz3ngok2jn8NfUpGPD/8bfn5KIz785eEvUPcDekHLcfAPB//94B9yhXC4/Pzg08O/5LafHD7A
+B+j6WfUOL36kpaURkJF0BZa+vjwZ7mDR3o0lk0zeXzwGZr5UK8o6vMcRbel3MG/U6c53rEnB48O
f4ZB01Qei24e8ZDVah3+GGP7AAPhceq1+N3hTw8/whh+ikJP0QF1F13oz3Po/ac0DzxUUz/8ACVF
VTSHTX/Ebf8ldfPk4Nnhz3l50REm8pS/fUFj+ACDekF7LhdbQMIT1R818zMBj+nbQBuH1n958Ewt
GXVL7VJzj3nxJGiYA6EZEBw/51WhxzyHB2jsS573CwEdU6/Vmk4Q5Eyi8treazl8Ov21plfL1fx2
0MvdXLpVvbnw1lKukps9hbOUKLB849btZbxd4Vf0mez4nX7T6U7mKhdykwe/5X0jWBATwhI9521+
cPBk0jZqdYHWqk5Qk/V+JxeFziTOCbb38K8w70f4+ThZr+5mV3zBu/JZtFrX6XntDWOMKITdolGh
/ieHH8rCq2mTvr3wZmzObXdbtvU/5Mo/JyAze1wDwpJlPqJTQvCFLp/RhIBnfhYp22/Xm26gm3wo
QCVSaGoq99W/HfyLOHxfPeNDJTDaA/7/CVb9sYCHFwTTmCHA6VMGYgA16up28RdHjtogNIEKdJgA
UbRT/CB389aNSM+0o4d/I44EDpI6NaiGE/KYsBLj1IOn1E+kRYA9j4qW+1Me3SOxTc8I8nl4Bw+/
elZmpCvQIY8x0vsT+VbM98e8nISXX3B5MfKH1F4E9QKP/DOKPONj8IhPCeOLBzyYjwGfwBkKp9G4
sC+EmPTBBE4yhyEWgCb/kLfz52LxntJG8dLwMjxi2NeURhAWWho6y3xQsfaYkSQiZ4uAZW+jXey6
W567LSjJ6dIZqxSCR83puhI25P5HT4QvXmLT0qE46HUB/Lnj9wDEk5PRd/PqZRMMA963+82mLAFC
mvvTLaebc7pdZ/cNUfACIROjPr/LHe8I1iGgY7L6Ner3wGJEKseGDnYhZfDqbQAmgF4rVBQvhcNf
y63328wi5Na7fktyFAX5N3e8K75Y5VzgNte5+p5e4+P0jBbH3ebXsn39qniBlhaDaRWI8SmX+731
c4WCGJ6lG0cxQryFyXuTNuZiWdZcvB25C4ka9HzSys2X5QbFqhnLzwta3XKaqF8QP9a9Zs/tFsSv
lOHI2hjUymraoNTmfI2mqeqQdmlT9TIVUmqviUljsRK15aaLcWy6u1V3xwt6wZBlpxqT4ECofrnM
pMzSrdJnPjeqcqR4OQFx9Om6vX63LUYpBj2IgKOGw4YTXOLlCwoAuzXfb8bATrXUa3gBgdixCh2B
3P6+esTQEv7UUBA+Eltn/l6TzUSGRkf14B8UEmNm5fMI08yciORKmF+LsENMT5g3+YDpFqiRYJIY
9X5eip15vQJrgumn6Uv+P37wePGxy1JyKZchPnhbbsEqXtj2eo3CijgZOE5ey9kACcW3LSHeBKV7
fb/nTK5a5nEVywBJu7mrFl90YgKYUWgZ2x6WSGwNv0guZZz5THCegtUlkvkZE0HFN2Yu1Tokwh4D
CgN8OqSsRMBTLA2RBkMmNFfQ72LF30yHbfqINV70++0eFrojGhFcynobx/WeRV/Tl9TOuTs1t9Mr
y2FYq2ntb7i9gmW/Fh22Qkc8cvG9XN5uuF23MOkFVTF+bHSv23e/vVmoUR1hIoz8qHESoP8TTIHH
M3T86sFqEqT/lThM8D2QTYiZIYbzEbF3KaJRWTJVJIOgxs+ZgYM4S3zX4Qc2YQk6BV+w2PXX4jw8
YbHwObOggtEiFtZoOPNk1BpeR5Kj3HFxTHBKQpVAHKVweaCUmihRMI+1t47VjKJby6gb1idkGzD6
cdbcpuC/vvq3yZKqXJr86hnhon5XvJTP8fMH2Em/3yMmwFo1kM4gdRQhvs5NTOS8IMA+CfJFQslK
WAoEdtyBptcfPlimxKOHywQJA1XcpNwPiaVXixfWvW7Q+4E4CDVol7BGRtXx58AdYOBer+kOH7nC
PqlDX/e7rlNr6PFrCuoE6Bvjiw+I5ypLmfNT2CFjitxUvK3hE5QtDpvjbX9jo+ma/JvoyJysmPAY
UxecwtB5UxFz0oxPXt6Mqblxpit5yiPMVVFr7jqK2qZyf/j1/W//PwMfHjw0xKWO03VagsTv4cyB
9RUMqZ0jODZ+yj2fL0elqwF2R6D+LHSJhbzkd6EIcjd88LUKb8pKJIFZqpeh7CjawfbdM/cItEZQ
MOMZ/bZzpVJJdaE2zKQtf6vWgjQVzA99zNrXZ4IkCO3rE9YzEu2AVumBeBbTnEol7RA2KgQjJTs6
kBpsLUmycJO1AMd5d2iR1JnxF2j5kiSEGs1VCG8LHowY8PCZEGtimE60vcLFVkksij2Zn2fRz+Im
xDhz4hHkEPHbQHE56O3deBcQkmjs4UA0pzVvfFeMwlwME/e7XSjqqQE1MLTH41pZnUufCxeo5Lx2
lcGsIIZp68YkA5TAEfNpombdW18vhDVXRGOge4nq5dwKAZwuKkvODUMNIVDL0VtDZTeDwpiA9HUg
R5Xpt4m4R3c9TeQYMVI2f9AH5+o3UjVM6qyfMq55KrgtjXzKpJyCZu0zoUjX3Nbhz9g2ARnlY7KF
pAl2T5Rpgw0bzL1B4QiVmuqexUlSzj2VOmGtkXyKxh8KnZ7QcLOG7JHQkgurxxM7J6wKz4SxQWh3
WTUOywFGxUYHqUb8klWeH7DST/aewSs6bb/t1Zzm21i+eQ/gjDXcUHqvl7d7Ag2uJvACd0b8EX+5
kJvJQgOTVGByVZy2DfcbAF0WbE0F2hHQPp2u2EpEUD99Wx0+Ci9YEHLocDycrRVpOT3mXvjYxVYx
lHxNvjREnHZcTlszC7NaKqusKZwm8VqUi5Tozc6QCrOqMyeWWrfurjv9Zo/lPgcIPnw7iC5219sC
gY/suaL0EkRGgnpEvycf20Lc3BLi5hZLJkyBCKS3DEFF/liJnADS5P8ugUaUjvxDoBBCFz8VivrD
X7CFI+SSHisLAUp+RjinFDla8aMXpZdaTxeHlKxjm33cusD5xOcKS1rJa9fdHeJGU49efB/0cTmK
GifKYykdsD0a4oeAbhxSM0A0ApEjD036yFI5wixNw38UOx6lfQmGXB6WfQb23HGhUckJ+/XPyRIs
zXD3YTv+hWGsehLSRfCmTC8FySLLs6EhxFHQJCsOMxF9jlSTSsWjHZpv5JA0IUvXpzIRkkXV4U2Q
IG4aKqcMddUoHUCm4iTSbobeSviT0JvxdQ3GfJSdZEjPl52goJTG5iDu6Rmn6SVGDUYrDuID0mrD
kWNSTWSM60o7PjJVwRpDi0SyfXxoQh04clxceexBcemMESmSrTFGgm4rW6YaBX6vu0GAY+A0C3FC
alrNk0Ar3k6m02BtUU3WoyHYgrxaqe2JV2k6Wip70XeDdu+yA87GhDJ9bhmc9PE0VFnx9Yzo7GHa
vbS0vHzlxvWFq9XFGxeXlq34lJRLQmxGa059g+0j9D6xgspHIasSF8hmQqLYfjCufSQinwj7BwsC
z5gleJHw1vqUrfifCXmELP7st8Ga5UxHI1IFfCH8Lg4el+kNfSErPP2NiCjs23Tw0ObqpgfB41T/
LJJMQu+sx0oxwdyK4G3Qy4eku8jJpp8QS0MiTknP/G/NklyORLCD51qk+UI4GbBPAlEHLWuRne3w
r8nNSxqRaLRwylBt6y5+FZlxZKqRxUZrJLUJxy9agcNfkAsGuUf9mL1FvqCFECbAJ0qcpPEpox+t
LRG+D1gCQ0W9uvfZM+spyW6YFxY0VzC8BnEM4C0Cro+XVjjRPCSvFFpt7WNGZZ6yxwb7scTKozfh
x/I2tJkx2S+VkEoCE6WjGMmW79VjxFJrSLXxMeDKt91uK9DUzmKdKYhzK4FKm94miZaTf0J2ARQo
4VtMU6JslShmrEy5rJ4XRMtzrw0jpWqCjJ7JRbLAXdth86mK2HspDfTgvqDaGFY5qkHWs6ClkD+y
agkDK7ohs5dUGot1rdJTwjo0ePpL6yZbo6WLaXqTGl/9xEotqDtMsABNQdWackFuOdt4729D8BG6
cN7IefJj4IVN0zklO4jT847opBPnM9R0uemxWo5Q5J7kof74ZtUuTsbEvOSqBJv9tEWJaeIjTMAw
qSg0tI9zLKHFd50OOe1otwDp0EwHlE16wkswZkiV04BhsN9qF5QVtaq9BdQDr06rp4ysJfxMbSeF
M34tvrbSqps+mqbX8nqFGfNsRxkkVsokOSTTb1IhAtWVXps4pY+5TcbqXcTz7LqG72RaPfU+m02I
O7DMqyeymVvYtS2nXXOVowVptGMzU847GRoPk6v4lakQfCyszaGHaEgHScdJXsGh8MbGbIM0PlZ+
fo8UI6DcCJ9osi8s3cQQfMJsitBqPLb1cL4UzUv5j2gxGIhPyM1QEHTB08Db9ZkQJ2N600cRFanB
b7wQ5nU1oHRiao5COhET5X48Jl0l1+u/Em7Xj4WLazj2xMAu79a7/s6u22vsNiP0OHfwP9lJ9Akv
532p+BXOAp9IL9LDH4MTQg+HPyHXS8FakBHo92DrCsvfv+oBYQhGjAcfXaNn7M7/hPVGPzn80Ao9
N1+XTqPCu1PK4RHuR07+oTA2iRYPPrfVm49FP1gFdtIhr9GntCwjeI0EZI+L2WraDVI/XYOOCQcs
/vyPZU90/WGMxyiKrhsR6sJ+28P8Ciuqip1rrVXhRL3ldnvVGgI+CuGba29WFxeWl6q3r9y+umRx
SSgzej5iOkjjqDpdFWNAR60slkKu2wqpyyfZfiyJE7YhFzSAOBjzdb0O740kXOnchJgHG6f1wktW
hIZAfEjsZwpbMhhtkmbpXO63VJVmSOIKlIj80hLmQH7aucmS1+o0QeoLkzRLtodza1ZpMtejEtPC
BjiTc9tE0fRsEmQ5pTOFbhWOHbyKQPwW4v/+M8T/nkzG/868iv/9VuJ/z6bG/5479yr897/I+e+B
+Q6mLrkOdGfulEGWF9p1ip2k0MnbKPP1w4GHx//Onjo1fToa/zs7fWr21Kv43/+Q+F/a6uCOBAcj
ABi2IJRBzOxN8nhHiHCP5K8gDMK9Cpl02+si4BYQdLHrbKu4WiOml17NHTGmOCtueNn1b7l1dFhL
e8ejMyKEZUQzj0D+GCO4WEcML7suyCNVZwOs+JmIDL4EX+m6Q+zeHVpGjABBxOtdN2iohjKDiZd7
sjm9jOqLeCy2hf5d5GZ0wPE/URgnyxXPdHDqzLnSmbIwbj8XQRVaNLVFWBy8YXIsOn4aBkraJJz9
OuYGx7IgC6v3IQhRwO6HXz2zXwtFnI855k5owePyKBSqwkwpFNHkwE0lZcTGT2T8LEu1v2erO0ep
scRnxo9m4yR4mffAaAY5tTAyvJRWLLHyUmbye4AYtx5KTbDFv90ppAtHMMS6QsXDZZIxHQEgoRCB
inKZR510OPxTaZ5oImBIx6WZHpnSzCBjAaWXe6hAH2auXSfI014t9zIs/ccbvVYzdCgi9/vJKelT
MH+vMlmCx4bbJlUe20JhHYXrd7d3Y5PiNlCalh7LYXogdbruRpU1SFWn2SxM/sWU1GFNFVac4vvT
xfPF1RPWX5AoQJ3jDxd2gxQnsxT3OynaqUorM1rhl+HhQ9Ss6rThQwJBqeqvV53qNsQLuJQATKoQ
UapyfBkbrsVaqW4Lmv0Nkr2Cza6zVqw3d51iz206k5Z0QL7RveR4TVqffgdHH1LoZEL20wHAIuj7
gRGl+nluuDokPY6Id4XPgdeGCjU+Nm0WFVAxGVfQTFopYUd/XJs0VLNVuFSQLiZVhyUVUg+F/198
cKVRI9vsui0xsG5/s+gVg57fKc6eLoJcHWHqw8DHXV8HioCetetWuZ3q2m61i1UA2mBoCjKAh3yN
/oVm9EQoqCTuFAY6GgdpBoFk/1aG8D8kc9oTMn59BLz5VFgkP2Tc+5AtjxKhf/Vs5KoAUa3vgqh0
fWh+2ru7xRawzJD9S+tmHLj4Y/rhXA8cefNN9MQE6xPhazpO+0eCI6DnL6DH+yT0+h4LkhouuBHG
PQAkv6dwD0ALTwLBhgiIYmBDRDY0W/UM6DrOrYXoW837S/JM50QAY0zahd7cb3oITQY63fR2ixtu
U6wCzZ/RNPXyxy/f0Gau+8NRjaqcXnsZjGghtggai94nXSnF22YUUK5QstxLhpMR3QyDFdaFVXu7
HSAZOGm67Q0wCo1q09mF718VZh90ABa05/uZADLmIiVXp9vobWWvBXZrqdXp7RaGVBqKT7doZkyG
wRQ3m9U2iLu/LcgxeDQYbMaZ0VtYcKiHbzecNiykFJUYPwjSXPBQqNafs6fDLw7vY5B2bniNWFh8
YiFXVhM7HfYmo5GfCnvOWEsiF8NtBWPvZYyWAfQiKnRqbCRZTmnVRNDpbR4VhX+ddkeTILkGctUz
Zm/u5/B2OI1RRisyxdHINtRxSm9FviVCP6oliUpSWuE3I0BTDvjwAfGpMchftTM8PHSlkfNcMSc6
KRFavN0em38mD35zNCw7fCEpZcZVMvNeZRw4Ek3BL6wwvIHm1szsyXGQ/vCzFq5iZH+GHfiggfjX
atNbdwmVb3e9HiQpGKm6pL9o7o6PBU6eUS5mv4TVEgMMvfbKZbAPLafpve8uU3dX0Vu8wsiTMXsq
WnxE67p4aWTDM0bDI5udic9yROunc5zi6MGohk8rtcfIhTgZlhy1wrLkSDj/X0wnyF7M9n321c6d
OP2H+//7xOzp3FcPF0f1NEYLw4/HsNbZLTvCdEl21cyEcUSxeC7RWERQVmdCSMhxSF0dsUEpJyHs
hZU/JJeHvYxxTOGi26u2/R7x5Tja4MvbpAiFaiP7iPqbsHvCk64H1U8XjL3fKpw6ZwydVI5QCjH3
gllzeRmaQF/JacohpQV59Xi93aojvGPb/nYhEmisjNMpHkiGP7d4k+lmnrlxyZ3THStNJPrhhBD+
pucWDEVqubx448b3rizZckZoihazECqClU4s5oxU96BzhmKHTMzdXtGpk8lYzvJKvaxnXLzg1eN1
BSRclC1AaBJtiL1DM9BnB9BUI650HJ1mmYKEnvLh+lgTL1bU8PEP+jUoj4OyGYswXO5z2OqNDEFu
p8qKdfhyu71tF0h/mAYhopmDBNxrg+WfjGni5CFwCSH8TmTioxgSKA/eWOteoHyIrHB4jlAP1jPw
46tX3lm+oh3J59J7rLvYpy5rsIf2+mty8WUHGHK2/QmrdagTzjb2QqY1eyATr8GzZlS/NanTHdYn
JZIj36O/YjWanCvplr6ItT70fMuOhADu1zyH5HOwCVWn3qLQOLiBOF2Sv0hed7tcTlXK2DNpbCiX
O8RiBPAZqnYavsgPdOJs7jxSLJ+bOV08PVOcPmWK6NF6OIXuBqJ+qpSCADUbSEEalKemeqWWO9X0
tgIPPAQk9MwGWs5OvC4elbp9UTu74tZmvN7WZqnmt0bVA6PUc9KGrF+ErZTMmIrsJolL66+5qkEZ
q0v5Xzih3sPJCHlq+C03rs2OQtBctHAEoBpdd72Sx7KXT5zFHmGLTs9Mn8qnx1pEaiY3Nbts1jaO
7iV1E8evFtnD0dWuqD17fYzCMspMOMZxctm/ER7/UuR5IhNPPhUCaDrmxqESjQ3f5NFo4uVs1LWF
Hw57rdHPB6S1Pfz50LL/FCZoHFHyaAs5hqqF9DQasZFOEQSRIG67zais5fYceuRW/XYTOhnQ86o+
rmPhtzieOgJ+yN7YdLwfgsjRlilR/7Ycc+4PP/n7cVYxkMbtKkw4RLGRM4+sW4oQQKHrNjNJuHZO
XInRAv7ltsBd0a/4Om43nF4A8qN+G+g8RNCJJY0hzPr7GK383vM2wY3xr1V2ZkRejIS3n8lVc5Aw
mMjvudD0obCt9jMol7+39O5ypmd92hIKJh8rtQPOxxB+e9ugrcSEChLc8rfwfvP9kUB4nLT/QwSR
UdaCIYIJDYnICNe40HU7mI0UUIwIkdV4FUgW6JsTgA7vuzg7majqgOVwqK6yn5Ml8AsKZ6LgrMMP
kjUCCu4zxhBdCN4zMQGwyl9TxhqTvG9vb5dSSDx2cSobGayRZIRxtDmGJNJWE9ZfonBcJGQ6zK3f
EDwpFowSZEIUydWlWb8K9h/ygy4STM3Ci6g6M1udPlednSUHo2pAupuq3EwDFpkHpEOp6Aq5OEWM
KLpZWtHCcINEujwq9iRbGM1oawzjV7xlAOMf1WYRKbHoYR9xNgEbNhjuxurgNsSiguGQo48ns9a0
RbTp2jVg9IFBfzKxqpUlMxypMTFMNbxCLJ0C0cfEjEcocybtEMJ5QNHzMrx2fgT832mPcdjy8RGY
Z2wcnaS2RjIbQMYYNksAQbM7e9XvVoP+mviOngmbA4P+Z3GcYFQpBPZ01wkzOcz58+dXM5FnONgW
TFFex21vOnGL37BxY20Qc+eFI16413fsZGRKZEQzUc8OtiolbbsJ94XR3iBD5mDLfrJg8yokNDav
CecbgTHHa9HOReukGHVFwW+h71EW28hA/ouHGZRe3f/16v6v0P9/+uS5M6XTZ8/Onp9+FQDwX+P8
C9ZgirOiTxEuRjQA5NDiO92lTffye2ul94Jv8v6vmZnTZ2fOSv//GQQDIBZo5sypmTOv/P+/jY/m
CI9DutwDK5pzK7gjpE+u/iV2SVrm6Ha/W8ivkNCFm0PAgVLYHiW6d0FUm6t5a85bLxxz9/fdEpUB
DHEafPcWqMquJdx759LeVfIz+Tnq1au443SHruxuxRtrZHQDRz+gGs6YNdqyh1qlsGlVLuzRpBw1
fKdEegDpAl3Z3N/P522n1PDqdbddObY5sNuYAtqnlQtKquUqt1wVlr5g5DggnTjNWp9cTWkgvRF7
wcGXkGWKPdw5QPtg18etobvkIH2q2jlyVbVey1mbB1EK+4D8xx1IKSg5r0GA3izLF8iVBzCwW5Xl
+TwZ63R0N7tyfczO8V/KcGu+cgd37PyKb7aiPDXCGsQ3P1Ek94NYPk9kPHvAV479jK7YEm64yn4e
hkJ8Gun1SSlfzo/bRejrwslzxCVeD1OatDcEWNF9LlfavWbper+15nYvkSW+V8h3+8Vbb+ftvaC3
23TLeZFHtrabt9W3cv7W22/mB1ZpXdTYnJqZnrbsdbRqL0hwrVv1KJjSwexYncjDhYG9xpXsi6i2
XqBl/yi2yi/y5U17ef5iecGydyvT9pZ9z75aOTZjL1acYLddK1CHdHA3KydO7M5tzZecNcqlgcPT
BBt+GywFedzcs0StQB+UabtdYhf/Cs5PrZAnKI+MbqMg1qXQ08DikaPcbQJxePKtFfJQxj9W660v
UyPQyNtjb1s52YB0XDK2jRI1PDFzQz/hq6cOP4L5WN96xUIaR9DEojVKNJxx4FnnX3rEKRnk1VYU
TfOUfecffgsAbzEaXkjFYbAaNPy63DYcVmDWra7f8Ukj3u96bjfP+L+wsL+/ku94tc1+p9rxkegW
C1Cru5v6x65DiSv1T/99vy1/rELLUWv2IfwXRo0Ampm9bgRkRtUAfP+7utzhA06NQXbqjxOrQCsp
LArqUgj2TJSl+Ho7vBh/M4BGWnOCfAwwNC9w1ppuHeeB17pfubH2HtBliZRkS7ik0sPkV/J6BjU4
g2CR9G9E2oBQm0946eRMk8+9Ola15XQKhZs4rCs37XCZVm6ullQia9q6BatfSm01ba/tRFkP5QQI
LExMHEt5Hd8wvSpbFcKGC4Q6+J5Ouh2jSyhj2jYXbNqO1j8CofgXdQR0Go6MIwAfKsL6/9NECtjK
RxmIgYozLsqowO/zye4fiORshz/G2H7LkPgsRGYZxENkq0ULj7gPmTMNfynCj26CpOm80FN//FIR
z9gLSDik191lqnCz4mw7Xi+37pJ7T8j5Kcj4PnFFSIdt7wk4K+dv3li+nbfpUjqnWd4qiS92g9US
QXkvL7e+eBsO8tgnyt5EZhqciKn3AjoWCzW+cCblTf6HxcXlW5eKt298b+l6vmxgC8GXiaMAoujX
d8t/tnzjekkE0nnru4W+NbDsbTmbmyVqsMBHZhP5MzRrS6B/s+RvWr0GHNtzS3Bv7xbk6ZbxbNsl
l54G+/t7RMLB4RWslelVsJGCmn1ISCPMxhOjTcLdLwaCAoKAcNjvXKIiE5LCLIFxfPUpe+Z+ItLL
ZCEva06R6u2SYGCPQqlPbJeYtQSHUpBfQTum03kNWaDKF3PY2yWJa1D4NyBi96H0fSxvgs1Jl6dH
DIVfcqKcX5Q48aA8D5xdKXIecgygKCfCd4gyGvmYFIk3T4tgAF9yk4LE3qjswSCM5p+q9D+84vdV
POCnIiNQ3l53t9NLISyU4nYPfwmeGaGOQwtRUsm87UO5300rp+6PFM0N7GsVuaXb2NLdoAqfKAu7
Fnvo7Fjz4ffy3eN7YfHBH+7/Xfjb2Rnctd+qhK+PVcjNdGIiLCCezN/NffX73PG9a7hLZO/GiuaR
bzbJ+/JWHylXiUXOWyWZbS05JGt1cLcMOhQlFSEs3TVhCc6FexGgGxAMmVuq0mBlQUDpbvluHMkm
Wz2+91ay5YejWgZjvF0i6cqy71VwrhQ7zVy3wT+/XM75nxVpynFeTUGpYHIpmVHmaVgmwUZ9ybgG
nJM5L7qT72USpviYGIE+l5e/UnJ3SajEq7FHaH19XuPXmQOILihdFcMORZ+x88oDERUamU9IA3iN
EQEaMicZq57YtCP3AJ7LnHl+aIW8IdTNDOwzrM2zBjV26L1pkTS6CdSxOzFxs0TpJUAv88zoMXXM
W6Og8dcCAPTuEFbVafgTwleCPPIaf6Pk8SWCcgoHELsh+FPl8p+QTx+FN9eFQ/3GWYPYIblZkv7W
CRCKDWMoECFQljztNehYUndgSE6DAfSIcBRf2kLzV2Hpd+EhXcizUbysFVOCRrC0tGihgWSFGnjE
TX6b1hzM3kiTmbe1GvDq/v4xiXetTSB4l8pfFMkmC/HFuCowBieZ5kU1Wbps/dBRVE5SKXGkHoai
5W4JVndIXyC6/ju4Erqwt9b0a5vQQ2FGJPStuQ1ny/PBRQQtqMIbUESBM14sWAOtQr7pFlzb45N/
LGT5SchfJNUh2H3FLxMf1IXYXmtSrloov0ilxYrabsics+McdLHpWskFRLNILSP1ILSThs63naWT
NEpjNN1dKhxAw9Wz63bHXoYaEjAHVZ1SAE/9aOXEnfodeKKUkMri+FSJYxscpYuQuSv4gmSa1m5F
viqRJxkc/wtTdy5Obdh5oSSf+tH5O/W98wPVzq5l7Vbunj2+tzu4K96fw/uZ6ZQCpQAw6yJ3K0qK
Xqd+dHbl5Klz51djTc7fPcENlmlUA9IQ7pICDxOjSbUqu3aNlIhLcFMsFK7Ss6sRAN7Czrb1ubxn
e4WWxTpDaAKV3m8L7AbPaGtiorCF09rZ36c/y5a5yfegHQyoVC9DQVgnvTNndF8Wf45tWXtY9ZmQ
AsTB+AY2MMcZMYm8qYPCaWekZ4gI3HhMmcQpubkQEj7kK9SFD4mQn3Wi8Sg6xkZJ7YQcx28TuTwj
KqHnmRRIDFXph/8mvK5dXMhOh/Eh6QlIg74F1b3B6YVK1l6aioQX92qlB3VsjD28qtd55jQRZC2S
b2aI5Ob5zBDHe9+kON49iji+x0ihvMXIZ0HOaNMQy++BzQhMsXwTYvn+PoXV++u5hRLu4kIgTlVS
CrdOXAld9+Q67XxEes/z3jGewH09zhacfogGATg62CsJrNCcJVq0k4/mRWNJkk5Z+McEJen3rCi9
hiCiG6L15+ocZHUR8gxZbeUisC5iisLX8m6kp5zS5EPO6fRYgvgIZoIvqCFVF/NvSGeLQyY5xU2m
F/cqtG16VfnYpTJF4fCyGCIaUCr7E6ksVPtHHrV9DCyuYlMiiGzRGgzsXWsAO2GSn/DacIIFO4Hz
uVYApwxhLK1YDf5PG64qZxESzuRcGDdI1ImyA2JChjAyuyHe7o7QlvOxaUmsburoBYKPKvgnJtKa
M1XIodnAaApELclFZRBsrhEU6x75aoJaC66hQEu4DtYg4MnTEiBaMPe9Cnw46/52iTNGXYPDp1PI
F9DVOvAWCD7c/tx6seUTPirnxG8Lh1ozMbdH2cENxoMm4ITmb3hytjd6DQP7fK8kE1eBfSzkrxAn
FQjG9MYapX8BYwXfczFiWDXckCp3sV/dEkdN0m7S1gKMguKWF3iMhjSRGlVJDLLodFtunaoJa7tU
sCTGIxqBul436mhLeMkLwirtDcMw7nThgDpstLZX6rd90UdBVcC+Dew9IF342/rNenm6NDNrk5/F
Nbz22uX8dGcnR/8Xz/0J2M252Ey9kmqwaxlc6I1xHRkEwwv7t7+BETDT6I2oAi2ar7cbpg4vytBO
g4Hlc1mj7NvNhbbXYsJ3qUtOv11yXSD/dTBpsVfammpwu+rLkjhdkj+/7HobjV5RArnXxikXj2hM
rph4u1K7MD0vi4hq707VXoe1uDyNRWQDM9RoPXjBIuk18rrki3oV8ja0ee3Bn9y1BmjQwxw1DFte
elW5jrtc9Rp8vUvQ8xWi3b/Oe3sWyLOzc5f2fc7BAZZlUtAW14J/hb3XAUwBqZSPTQ+GVMDQEcue
qBBCxZVxoSKyxfv74ewNniINxTQQydIt5/gPkofDmbfAiIsertP1S0BcsabESeS9z9iVlo9MhsUd
8Ew4BnnCkEOK7api6SIyF6J4G1CDroI3B1ISTuKb5BGLI73Y9FDnFl9QT14wBcIm9OiHRQfYbb1n
TTmlba/eaxSnS6et12chZoWF3kUhuNpSmYYAU1FobtTsADcAz5MMGyPnSPD5+nkJR3bmTEGbaaoe
DrUpo946Anpfd+6t4kYJ+FU3gxiOTwEMsZvw21jzaoileB8q58J0adbOTZfO0T/4NmNB0K4UHLum
1r9d4bSKLbAHbn2Z5g18KzF7rlby19exDOKAn0CgQ+BeavqwHLVLHUwbG3Yby5364k2/1/NbDApR
TC6wjBMH/qDfQpTMrpxmTXPMYFMYVbH6Tq1i3pxzW/AggQBkR+4eHYN13NtCWmpRYjBXG8LN9CSV
6SXZgrbVLgmESj8qWtKuVwAKTmSNCCpoAslRCGEW/BsqwJ3cEn/YHaWi51jYE3BbXqnbqW2vgl7V
+yIkqHzy9LTtOgHFX3gsMPttHHTk7KoEc5wEP7vlLsNAssXprBbl2ooxQyUGkCYRKITrS+Pit3Vn
y0f2GTcockYsQnVDDgLpZaL1iAHTEOXxrg3hO4UYK1mK+M7OCQyU8Ilb6wN224Y1uRYRXdEfzzku
rIbCaVTATPrckTq6IoRNmo64CDdTYMVKi0MRN/DWSkLdZMlzIAZZM6RRx+CJeuIG+DxdBAFvjXaJ
vxAXCxBb6EHEXaOgpDylvAA5Bi2mYsss+hZU6YzibGvSbUL9+C8QV+4rszFn16Xw2Y9l9hhp9iON
Y5gb44m+dCZe9DFRHsuNqIjaJQYf202ZoTprsgxZfaW0B1gRkJGA34vjwm+N048U15yuptIxDCwC
pEQ5Cu0LXHI26lZOwseYrBRg0nQXolQpwJZDCzmXI+AGcS8UCEPz/nZ7AV1cXfBO5Ctgn+dVWfxA
NlreZEKNEAghC/HXtku5QhiZuqFye87NpDNySrWGLzwxw/PFdKI2QgiULJ9W6IjmFrk1Gl9ssoQ1
vUGFuLy5HIXmVabmcAfUThHaezzt4inFqC3jrFeuOjt3bdf03VNztYYtITsdBRhbYK7W9CotLt/s
rF6Gy5uv7kIBbEydSuyt3EU2HYQ1VUrH96CO5kNZavhBj05wqGD9EaLk7pSmSMeK0d/F39WwoTo1
lLIGwaASzv/4Xn2g1mD6LoHmnGTyVI4a3oACiU2LcBmHwxb/loYHDWV7gl0otweWxTqqkUyG3HwV
cn707TdgLCFBT6YAmAmgq5MAaC1ED4QI7bjyDGl5vkSuaKUt+Ohu63f8CFIDEg64dX7nuaEU/b6r
hBGvIlGYy0uJdJbXsXfkPW0p4LAVyLTJO7aE4i1SfsDPWzjICNey7v7+FN9w+YQCl/f1VZ1f8nWT
D/aVdYPLwOoqS+Dt7w8+3aerlPiuyMf7fJ0SxRGys8Y+G0JeIKkhZeL++T6nIH/Kbd/nbNxQIe9T
e0IntB99+jEbUVhlty/DET/fl/m8yXbzMV/t+ZTG+1Coo6Q6TTp76HanPKG871r7+57W9JcCn6RD
WpepH92pn1g5eFg8/CXyaq/OH1c12paoEpYknwJxKxX6/pKSNe7jgVgHun+K4wlJTSjy87wwWkqY
M8giE56zwnyZCAev66f7wpMSuYt5vfEuF76U2RhI282XZCEpkTW/T+tPpffJy4VNUY/I8WRfKvCe
y709/EvpuXrfuhOcmPLoYEuwgFTiSRQt5qoWPbYZX2cPEu+F+TbScGTV91J8kX4OoprylNfjicr3
/ZCccg7+keH3KcEhKhm/yLT8O14PAHYRqszH8k7Wj8mB5eATItxD39uciPEhX0L3Qvj6lPPJZymD
Ih+DF9K4/qhIS1BkHgGWd+GAoF9y5eQCUd/CkEJeTFwlsRE5djV5IIYgdj4/WHHEWVfJ4Of3CMWU
HVv4vZZrA2HO0jhmyTQ3KsCFyIj4b6INgd/ckkntCH9IdL4LRBNoKAc2lxWESsksVKL8b7usmulG
awufWU/3CcSnv1WibdpOimZHpIKTeh1WdiDcmU2WVPntW1fD+HCn4xV5MMJzmsLEZ0szU4LzaZdE
xOtNui0+IL4Q9AgaZOxit19FMAGJEMkiaBPZPfJg6bB6aQWC/sYGp9GXBT0LolvQrYHp6/kSm+Mg
QjqBzFln2cRcn/kxV7HsFKSpZeHmFZ0nPdXlGpwB98culNzh0erqpScZoURJvoBAIIBBl8xGCCGh
CN6e9pAE2i6ot+eG4Pbe2BwqwFZ6IPjdcbSKXIFEO0PvFFctekOqMvcv4pwyOpoUIk/MtxzUH+jU
HdJyjQTQbqso8uAMNauL8g0fqnmjeDC0uAA9Eeg0rJzIER2I+KZhBTt+B7FTXRHNNLRnKIeKnGt7
aPwSl2Wgo2ItARgbMKhPwxrOP3aFaK4k1X6FDZaskSkQx9pcRnPgKknLdoVS+jouCEee6mo7c64/
MSHVLX3mq0SMBZ0zyBTikSR/EilGnikEqZsQv41G5tUzuEdKLCrEMYPaw3q1ZczFHHogh77t2ojT
UqIcKtyrxDjQaej5U8RTd6dD6ItiFDi1WN44kWTlNWTILqsoweHSyguTDx8NVNnCVNdCdhVRAvDO
FlojNQJrLTwB4pZciWXnjELEKI8aJuV5HDJKtm+kDLGmuuiTnCRPTz70pRCP+ZDkk+auktEiO7qm
y/lwhFoDVu5XjC7m85Hzyjk7QK/NQymeWbKeGIMVqOUUGqthx2DXlcKJXP5FLL99E/o9ReG2Kwo4
BVxKLnbanpmd1kB6M+3lQGjVef4K7SW8ePFuLhM0HdeOeQrAnqYA9UiSXIi8CRCUPLcNec6+R9Pe
lFC3HBlf317W0NUfwDNBnCTFOi82EFyNIL4CBbuFhyUY77BgeUbIgAtoeJNj6a4W9N4OEhZVU+xk
yCBDakTipKn1szu7Z9LSZClwC1hoaH70weyX8IwAbimo4ZpnoLNj+qzeK6QMMQ3khs8dvbSsxUKL
IcRuSUw3qum2P7JlYykx68yVlDSHmz3KWlIXi1ggpbaR7SzSLBJPb4lJYSCdUS0GyjMt21qWCup6
z6Inj6K56Ajw8lK0SsJHUct8IjJMF7b2jnBcVc3w1ALdDxgpJVoRNEJRU02O0h09DdeLqMPGBhyI
1LGR8Xhy6RRdvQnntXXWoGn8Lc0/Fyqz2IjwIKvnb8wq9LWR4cwl+QQVUUQyjN5rYouRyM0On0hO
HA8FY7gNxjD1bcRziX1fhAROgpj0HooyxpB9dTxKQYxlWzUIvL4nWa7yzCwwn9DOXMMECnsUUVC+
ZjNaK0PNc82iAkqvtyeeXxug7LUQyZ/j4d8E9VunHAESAcilwoEpYCDRlt8agJW5IRju25mik7YU
3C4R91NRD+zbMcwKc7JLAacdYb7CexPGr5mqKbwbccLeEqjmLYVqCKlLmeI2m81DHH9DAsYoVK/K
zQvOo6z5JN2C1THYFwAtFADky/QlX5snbs/4nLeZnb//kZ2DRQwLndfQGPCIHKAAHR/JSIXPjQPM
8a/sKPmcfJ+0kxZhhZvA4uuJQSQhjVU8n7Ov5QepYPcyRzewZ09PWxknfxg1Yp9mECO1U2DAS5ze
S4IWE2wExSaMkSnFSgwcRMz4PF2s7Arjz8V41OtFwcRIvx2yHMxHEE68vBN5q+oRCkHdVOFiWzsk
K6w4PoIp0f3dElWpBTvWj2KWMYTtOYHeJE7pY2i+1txTlro96Iy3PLonUUaDw0jY7yFz4BY5Fr3l
+nT9YBng1RPIs3wOJpsBGV7QkgipDLihafGoRT7cJbaiI3kdX6oZiPU/xglN4bTEf8EQ7u9vy8ME
RDQbw5m/4czlwmXyuY43GYI1071pN8QEUnxptXlyiGfsSK/amGkzS9ynNL9S5K8F3fUimzqFtr8m
uiBVW4aLLUJTvR4i8cvbUL/bTR+P5c+ZVbaM0NreiBtD8wd/Fx5UdkV9wQr4x4ye6Ia756HAe0Pa
SAcS6jTA4ejs78eORUgxcHThwi7JxtHOAZ3+ecGWtCqmEK0EEyUii4UZquQA2Hp1kaElcl5XYjzo
qiKLbwoHY6v0HjyCYO/ISUZdCm9S+Iqw7koxpQ4iFgboKrYyExOalkYqh0qrN4+c1Ud4W6am9FFl
bnIRkb+HU7ckM/ykFTVT/WiMxEckMC1BsTWDGWgvzCHBiu9fH/z7wW/ytplMAs//D0e1ki3oAwS8
aldT4R2NLXWi7Xx3Zv18/fTpeDPfdU+dXJtdj7bw3dlTZ07VXDRSizYy5bU2pvTS0ZtSsLURbzNa
SmpyuZzZSbQUveEylFdopVQqZRsSE8o9mRACx30VCrgx913uxNCsQ9lqxPrYVWQWC6rUGbuS8Cdu
cKKQSdLXjTkpMAXKtbM1og6HBYnbQ6j4xoji0ik51GCuj6rAXtNFI7sp1Vobr5ZweKEKu5XhXtJh
ANTW0JJFjzWf98aZphYSqcbV4c0KMKKCi5Ux/bmhUhleUvEPVHZhRFmBPajkRT427hC5nSvg1hiK
DkeNVajGhjeuPKYgGY4YMZhQKrc9olwLueKp3I1R5ZwOFbs2uhj8tJrNNae2SeXfGlGeEgt3+xq2
bguV9vfFnx+IP2+LP+9XcAXie+L7Zai//4zdDaSpJJB/Gy7F0bn06oesAWtLU62P736Jg2ngxCSJ
mL08NlGSIfwMLG6Fm5N2KF94EvT8q8QHuFd93DZEF4HLZAHadH34EcXgkSuTac4++OROaX4/FDHY
3Gxam++5PA/XcK7hkSy1RUAqkz8SHkyyHCoJJiY23YJ8SXkUNk1uXDZFCh+gJ9FRjBdbiTWcMU27
PlaxVcv+c+5FOGk7O5DM+WvNRUbjQsMt4rJ0t8QXT1mUXIziVBaxnRnBYjUx5vFFDPuS2LsCE9Fy
JDfULorveOVYiijqD1iibMaO8EOARuThwFrxS0q0WLXbMSgxdn1l4o0L+clVgEOhwWPJT4DVnnBa
nTnwH2/Q92aPvl6grxv0dTI/ia+UyY+eT9Lz7548P0edNrCou9SZ3ZCsWiMW6gK2bVG7qG3JaBi/
5NXtq/JHA4fML0lapXUms6dPk7ZPFHnbvhdhNcmHFH0PRNIMXXlA30lw6hF4qpwaxiPOkIGUHPcM
OX7dUGStxaK3/wFSvciGpW+cUwHJf/jJr5B/RNUlkSqySYs6TGdD2QxsdzwdfFoY995afw3jD9it
H2r4poA95m39Stb5Ix42DDD3YYjR2tmm3K6mEV0OZNIcluUMW3mPZhTWsZoKq1FsOjgT11oO7UxU
mIbwgzD4VWLVVPQpMOfbExMdPYi3rY7O9kEtSWy8FaYAuRp+jePomynmh4Ww+Lax77vG93vG9/UI
nJiw4SmNVeLsz5OO+AMj64YSnfmeHx1N9zMRhsi+KM9FtgF1VfpjEQs/VhuP2P8E7lsiN5W8o+ep
aOPXsdhAzvv2iXRW+VBWyUkIJ0n1M1Zsw/kHAe966mqqidPxq6jyKnY2bhjreM34/v15qcEmZgQI
Vjik6/PCMlKj8sOClQi2s5fU45QMfKEBagnGqBg9FVpwwoJ8fUa9shQeXQwpBNkG1Jqp2yx0fSLm
mkOgf4ukNn+fYz8gkdOChX3cm8v+Uw9l/pHPVYYCEcpJrkJSr2ekNmA40JsfxmVG9rMkvJ6MrU/J
b/BCZ0vDW5Vy5yH+5axpMiz0M3GvHyO1X8qkUtG2HvN9AkpHGb4JfaSfsocYA45K6UYjeGqEknO8
6EtEeb6kaX4JGhqVRwk/2hvqh0j/A43XJUQNQMss0wFxBcsa9h7RfOAiZAescHgPpgbfxW/l5TQz
NS1BM9pu8T3y7H2dGYmbV6Zmzk0DTKNNo8hMrEizwr8Q61BoTM1ar78+e0KwIn5QoAbNwrImvYr0
nFKG2lsS7Sld08zs2VOz4i3wVHu2IAreAzpuWnb4Y6ZIxif7aoSwLIzHfzWg21UmECIsmiqAYhjE
QthRRAHBE2Kp3o/UbIR5MC/hgQ7zzPnzS5GCzAFQkVXKmCUsbuKb4gXuZnLFugvsbolupECT9nU0
Kpf3unQvSa8O/ONbRVm0ObqoVV4a2O+aq3pV0sXLFR0u6Csce3l/H7sJi5qJhf4M6/h+iIn+Hsfr
E/bZ/ExlZ9TYhGlCmCqFszreJR5I1B6EiCuCXY7vqfYvqKJgnzh0InyluKc0wnpMVRP6tkamzaoD
1VpD+JJcZy2HlPFZuISaODpxiXcjyV5sgWRiK0Duy8Lp9WEcFefLfw7XobvAnmK+nL1xzFSnKXH0
Il4eD3KUz4yboVVCHwNh/nmK3GjHLkqX5CUSEULZL2lAPvxLSkNAmJixOvMDglbrwPv0bDm/JaLz
N+xe/AVnv2JHZL5wNAIS9DA0jUVYWpUygaHg6AkB0rI831S2wAb0sMK0mWvkYM30NWt/2RJAslS5
hFLAhSPtm82YfbNpANBdCUBkPz2+t6V5R6AS4J+r+vfSfD7nBaHFn2GZUfr1bN/UDuXFmLueAq/U
XVFJXHn7egRuuytLq/Z1GYVXgwWoW3HwiHu7Nao3YIZbWR1K5Ja3b0X6ayish5WRy3/dvmXRaVKi
j1jy6qjOq1k9N8Bood9qrF/dfthz1Ro0h9uQd91Cw14CydXA0rQGmh+/fKGi0ZV9zZUJtyFh2kum
D0FTBZxJbLokhAwcMtOJn0QcMfVbyijXVFaqwgo1qry6P6CDkx9qtAjdAsjof1SDXNQedwsMya0S
mf12CzHGRPMctwaG/eYYom7T5xhfka9hlHuJCW2+EaMcW6x8ZaxqkMlb5OZZkga5Jhnk4tEb1ytq
x2VMoiyQYARLyuiXxiWWtA3Qml8Ji9rGi9Vsr9J118gYTyOVAo/h3uzHIDmlSIOZBgWbvsvlbs+X
1qDu9P32vNY2fD/9mSlxkZwPdoLJE1qy9q4ZUq4htSmLuym83TAi+gQKf1/qOKvEmrv4MzFRNd1z
h/BG42n3iEAs7e/LfjBg+3oF3PmK5sCIF7bDX2C4V+1bVGRpfma2fJ5X9LZ1m6ML/NI18KA37D2R
16183X7f91vlW3ZN5JYKyit5eiJTTeVh8SWFMNdcbEJwQT6jLhnxXRysMnJ8IOCgHnzXa+Mc41i+
4wFp9GTBKxQWhyT/4tebYlfkObvq0NWlUAGKl9+Ve4ZDRkiDDHbkpGNgGHK5/T45+tTETWeA0HWv
d5uT1XWEbuX7XKghuOyqYjd3QGSrln1FTuIm8W0Idd8sqAWsRhawKhdwj6xNcrBlZrZ3lLqtjV1W
9AbJ2NQEFx0264wovBZZBnHtVpnKx968SVjg7ht1byvHBEkTI1lMU8IL8T7emEKlC3dP4JmhChzS
kqBsqp2QYKqWyuRYGh3dJb4dHeMTDEkuwp1kdCMYj3zONGypd5RBXvaPbPGD9EIqJf3xvZ1BHhO8
G1PAyHV/Y0qM48JdxNZ7ABcFa3XhxfNdRORTliV6dYW+XkZ2oHKNtkA/WkY2kfLK7Fl79qzx9Aan
AyivFGdOlk7b/K9ZpwEP1/IeLUU5v+h1a+RyVguJYHll2oZDRdepe31QUFQecOVFYo/KDg1dI+gr
JfY7CqSneYRzqNrIdWxfIY9kdnNb5JPM/M4ABCKKbaEvOhZXIyG5Q5q+9I1ZCjuJJTES6LmlFJnw
OCBWEgg04L9GVpQ/JwemXQOT7kY11qS7AYfxV0J1kuP4uhdhMlQVzkn3ZoyQOqQEly182O+G7lKh
7lXSkbRsej+ADh4T80kvaypD45M4kugZk8JIEpUkI7r8xP9HH1yvXHMLSzYMajLxngV8Dt1utTKt
3F5kQnoZ7YYDgrQIhPfE5u8o5HdF1qj7/PMdHWEWMke4wEl5Coch1jgRvOHvpISHqfsmdiw77bW4
tmIJ07LSXqtbLBCVl/ZaZNzQeQ+uyIRVEGBM1u4doOeR7lQDxSKpVRScUt+VaRsAv6dmzwveeM1V
Oc7xWjbNTG3+FrGzxYV1chjEYITLEwyd2obWcO3QbHYizsoW1oilWnORkGnNLZ+BnortarZymhr/
UMCxh0a6oVYCAw0TTRzDr5hDFtyhZE5e8tr+bRaQprpoKiGs08dNuLCioy1hMgbeOVGhGdjH8Izu
RScT9v7+lQuVGfe0tQaRanOwDa2IC3ZdLrtm2WXGv3c4ZPOd1KTQVbQ+IMyWqCwRDRtOgHuqfJeA
X5bG6VtaN0agf6lAGPJ9qdrasa/gGaSdHQsWZYDU/n6BVGc71uqJHU02GfibLuXicXAlLBW4ggJX
tGApebHLFWgvNyNYAcnrj+8tMb2XqAlqOOiKwqcJn/nnHIgr/eJSNOKcsuPLiHMtlDaRy32UtpsA
RTnP6jzAGu8wLoxhMa1Ju2uotoyhQ1P0ZUyfD1XHV/9Gs/rqGaW9f5SYgQDfUOXymMsvUfkBkjdU
oXs4+FcVI2zoUEb5C4urGKCo0Cqsb4uIsIKJNYXP5Y6xMUNc9hBqikYo0YTD87dsdWCUr/BlQTlx
G1IOidPvSTxyPfOsUSHykaZMd6ao5QU3OqTz5HP8zZwyAtrbExNSDjTZnPcQMWZJtQAapyHspKKS
OOWOKD+18WpsHei3uH1mHvQfkCLPYqwnTcfKavwu5dCxd1ydqZqYNJR2gY7l18BIjUOxa52w8B/L
FxpS+iLfn37NrztNeTVO1Cs2xu1EeZ0sdROhTQp/MDX/6Ft08C4bspVXgX5NsG76zZoAjyA6w/jP
Vi5/RAZW9g4g9YEf+gRE1svquBzC5o+OUMtqggx4SjUev+eDq4V2JLna3Kc9LbLL9EYEPNVDa/+O
GGtv1KRfQrCkUFbFtl1qrqK7z6S+K0Z2xGg1XyeMMxskmcSMQZuYqGe+l9E7IUD3tHOO0YKC13g9
m0EjzUpvyQltDI1J8fUWR2JSLH6UCDs5tqHBZCP0OJlGH8mNklukdjVqRhau5hJwF1NGKJNWylGy
vhluKdMZpbcbLiUeM8rFMnYuDl0Es3l3yCnylTzTwDbobLPy7oCVdIWCcmGPiLKhuq4Zeoc1SefA
BhMddcmNSY3VFZw+MrRml7jGEpHobkl1l7KLsAAhPyZltXQ2WFAh1owkvUuwkuFUI7n0iCTIOmJ3
eIia0nwK4WlLon1mXW/KlKzIHAkXIcKkI9DmQjaO2YIu8mIUqw5DqlsUlLrwtU5FcjEJY4zAu5dP
0ITf1ZFZVfavWjC9HKDIqLpE91iBVdF5Ig2sQLWm0/0ZhUZxWTzgWzN65NenrSTnEMdh6nGkBsxm
m6i0WCCEcklImmRlyltSm6+jXCT2iSEjjYUIrdsvAWc3Q0w8mEsjEkxtxcKSml7E7Sy4Ecgh/KJs
Mf7RMmHQns9LlH0sitOtEC/HELIRsSPNRNTzm5U9r16WdlBb2nukGdQmrW5Z+tRx2oFMND4x8SYb
ULsrb8owlVV6RA1Yysj6punGqYrBm1MU096b8meKC6duWmqLRclvwkFT9RT303xpDkoc4UspmcTp
gt+wLzVuFyXKFZ4AqengqXLDapi+mBBLFKHz+Uz4pjE7UpuOcrpLZIYnpXSjzPJ0PJqfX9SR7mW5
e225Mj1CzLvSGnL65gRjnwLKWQ6yglfR4WLfS0mpJRMQDQ+moKzZRbg31Ik4rYp8fSmaZGesZvg5
B2TUUrP5U6JGTkJdzp06Wzp/HrY9i1MTGX7tXYa5K+RLXiisY3mOqQ0GngsQ4sQAwDwU0cFlM4tV
JE1AQKFDih9fJlasFib1N/L7hymmuBeITHXQFQqfkwaroJCemgZIsJtIHxCoiceEAmSCPTFj2Xyz
y4BuKVpHCJG41geZuNdP6EX/E/VNXkrUXUE4ogIlWuZl2qw5TvegCTjuCKKWthRA02UqyGTJFy2o
IqLAGClrt6Ld8abypV58XYPl4UqKORIBRJ5c3QHt1d76cMq+UYhs7xpdl5GcHAWsp4zBIjYrK3V4
z+/XGpyWFD2tKy7B2HE4QVMRNwgjiWesPQlORpQ2K5UrujQ8Gud6TJfWQDLQpbcOp117Bz9lgnV7
V39/124g1fL7BDbNMt2tt0wiX5Svzhy8zPCux94zz98anz89qlWJmGnX7xnjYtO0JxnataNNelec
QmctKOi5FXulHQpIS7x5F29kagtskZ70xMTWhZlZ+reym9YPBQpzgd0LW6/PlGZPW2ZtstyLJAxG
g+syhTgbNteT3KSxvDPDlhe+OiNXV/C79dtHWWSznd1KZOWwcJH1ik/O6lQMAwRQAxcQi6ZXfNe6
UDk9PTFhPtDftyyxioRdCrtvTM/PlIszfE6EuNg6AvyJZVaynd66ceqrE65WN5zVG52UPQPJTohT
SobK4F890NnlIe99pTlJYt+WPT08+RHfdeIhjHlXyTstSgg2Qt1irJBlf29I6dYQDQnm7wJluzy5
oaVIU8dtjbqMJvt+mJX1VVYtAblF74MRk9CXsrh0YUssZZqg79texy1yXkiKyzX5j7ePeEsHUiuK
XI2wjs4x8yJyJnuVmm3QNc4rXLDGyscMj0bcCYSY14bbXE9mY1bJttNvlKE6xV5Xhl8Gw8sRPItw
66HF2mBFReZDTrwNdoUBx7gVsy1F+qu4oOONWaj4Ut+caEsk8gNinS7od/yzODuYC4YTXVX+TUoR
gfbKxUiD4QWRmimaz1OAqQMG1Lg0MkMFOaSfr9lNe8i9Mp0YNiJov8VXyGg474SQ3BbqA8Ej4vrl
LNAR+9WEb1IEblp86aLiqTziqThaoxWqFKjiVdTDOw+sZJhQPiyz5tQ36H19QFhlCLy4yMjNiciU
VHKsPaw4D7eMwPfCiqiwaom8sVJLJDdh2rgAVC03RtIhBq4r7MTLiYEl1kZHZydWZ7gmp16JLdYl
bujr9LdB7W2Mw8BugEK3GGksi+zoPNssFKJThOAfyghJVjF0PD+MANQMhbv2vSC43Gjjcgmp5xSB
Iuj3squvzBiCxUr9jVqRclm53Ry5Zvt5eROFGZ1QG3L/l0jCHs3DTyxKEL/+K1Aj7Dj9QEir0cu8
IJA6USSMZPbhoUo9oTRyuelOchABHR50HPbYjuuBafobDnn17PLyJy8loy4oK6qonkYn+4GrcNHY
ravEpWYHEWgZh2NQcmZMmLRiy9hWC0BgGVJPApC9kQQuOoWwYVeRNy8rawDV1MRtlEaACmuFgO0M
a1MRwtqwQooMtocV4hgakScgMK8XDku0yEwpqG4wn1YA+SDqvLWZnchMzSDI04oY05ZV4lH1FNak
pPDijHjWpYu24KoVkuUp/DLo2/7+jEVpHh3suSbjlGeAufqaVYs+DdvnhOBI5x1TMdZPzAxyU+Qa
qWOY5gzOCLmM5fjXibbAuJTcT4lFwkpC3jZAkNQnG3wjX4xqjFgSBB2+7n0d6j7nzA+nGMuFOiQY
gNTocieoXG9EObBbhpHbzrykL4ZtNMSpBMHe+HQVZYWFe08KPstcUzAsXSgUEiAqN2q+RAioENMN
UsTAEKBWhqUR6xBoyxK1ll10Q0LVhqQRfL2rrjzIrO0rzLvnjgOJ1M2GhsRxtkWh6cTO9Oazl5sy
wQ81W8WnK/i4Yyt5hLr423TMESXC32/RLWD4cRnBB/izBHXCahiPuUFmL32B9kZS5F0WRUjDyy3M
T5c3QlNZPT8fnq5y/URY2OhbCPdZc8rgkJnvaFUih3UuhWvWvii0AmZhK1Y5eRLqr7dSz8JcJyJW
epINC8neD8ZOzA+1HqJuHJGbR9yBuuz27C5d27knnSXLgR30a3RBTrnHFlDJ/mh1eEQ73M3OMqw7
K8qW4+nigjGqkn94vF5vPv+Hf/w7oMNjedvMad6NXwVuJmYf2LiujnTGuNUxiNyIlJkhmkYhqWF4
4tQ9fQFUboojv9fHTlHa+mAlfLhFPHW7d6WOWz2m5X190sU2WRNmw/hS0M1zoRBTv4DEQkNWSzVk
yD31N2aGVlHJnCJrW7fTFkSFYYbL0OHbl0Na7JEvbCFl9tDud+idIWyEQ4jcK87OOSliyVo/2NUy
SXY/ghC3pfc/LByKncO18snifIEJt1XX6IbRAX7bCB7QZtzOOGeqpj3pxW0KUqS5CuyxjWwT80ID
2qHwQHN69K7s1ZXNezmZkRM2t9+LfJyprqEQbYQP4/JKb1XlBqjrFNJOeKjTbxPnbBQyZJgte0/D
LuGIJxz/xC1SdGfU58KH9PHhXx9+lOMLc34PZ73wPnC+MMvFzMQaDgZzmbo4XjaRbQ7kI+ALTQKd
AtseXq/foeyTdVmxpiuq4+ThUtKhgoe+FTxQQAJslOFXY6IBoagHYYttMKJBVO0oqPMOy940nAUp
V3wWenYe47ztL5LpZYTcpJiMcUePeh05+p6FroZN0Q7PFj1eRlUaTc3UUl4ngkNUx6bLwm26cNqm
+4VtUl/adMOsTdcZ2nQnp03XxtiUhtM+TpyPKdyxCnQZsQhs0Ka7dFhqHDLzizeuqfg5lCYQuO5K
HT0Nau6177z6vPq8+rz6vPq8+rz6vPq8+rz6DPv8XxlufEsAGAEA
