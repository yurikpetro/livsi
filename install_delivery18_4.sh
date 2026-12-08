#!/bin/bash
# =====================================================================
#  LIVSI · обновление 18.4 — бренд LIVSI для Яндекса и Google (Россия и Казахстан):
#   — в разметке главной все официальные страницы бренда: VK, Telegram, Instagram,
#     WB, Ozon, Kaspi и «Другие страницы» (Л’Этуаль, 2ГИС…) — новые поля в
#     «Настройках сайта»; страница LIVSI в Л’Этуаль добавляется сама, если поле пустое;
#   — все написания бренда (Livsi, Ливси, Ливси Профессионал…), страны — Россия и
#     Казахстан, язык сайта — русский без привязки к стране;
#   — автопилот больше не просит удалять старую карту руками: у Яндекса этот
#     инструмент сейчас только для чтения, автопилот сам пробует каждую ночь.
#  Ставится поверх обновления 18.3. Запускать от root.
#
#    bash install_delivery18_4.sh check        — только проверка, ничего не меняет
#    bash install_delivery18_4.sh              — установка (с бэкапом)
#    bash install_delivery18_4.sh rollback     — вернуть файлы из последнего бэкапа
# =====================================================================
set -uo pipefail

APP=/var/www/livsi
BACKUPS=/root/livsi-backups
MIGRATIONS=(2026_12_08_190000_brand_pages_for_search)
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

# Файлы, которые правка меняет, и их md5 сейчас на сервере (обновление 18.3, без учёта CRLF)
CHANGED=(
  "4f57498e4604141905c0fd52d8215cf9 app/Filament/Pages/Settings.php"
  "41a1c5865e1fde20e28b72b106633c05 app/Seo/Autopilot.php"
  "d93f885018762a11a8e8d7d7005ae197 resources/views/home.blade.php"
  "3ba6198ef910b49ce590efcb928b3b2c tests/Feature/SeoAutopilotTest.php"
)
# Новые файлы правки (скрипты страницы те же, что в 18.2, — для проверки, что они на месте)
ADDED=(
  "database/migrations/2026_12_08_190000_brand_pages_for_search.php"
  "tests/Feature/SeoBrandTest.php"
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
    [ "$bad" -eq 0 ] || die "файлы на сервере не такие, как после обновления 18.3. Если 18.3 ещё не ставили — сначала поставьте его (install_delivery18_3.sh), потом это. Иначе их поменял разработчик: ничего не тронуто, пришлите этот вывод — пересоберу правку."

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
        || [ "$brand" -ne 1 ] || [ "$lang" -ne 1 ] \
        || [ "${fav%% *}" != "200" ] || [ "${fav##* }" -lt 1000 ] || [ "$fsvg" != "200" ] || [ "$f120" != "200" ] \
        || ! art delivery:mode >/dev/null 2>&1 || ! art analytics:token >/dev/null 2>&1 || ! art seo:weekly --print >/dev/null 2>&1; then
        red "сайт отвечает не так — возвращаю файлы"
        restore_files "$BK"
        smoke || true
        die "установка отменена, файлы возвращены. Бэкап: $BK"
    fi
    scheduler_note

    echo
    green "ГОТОВО. Обновление 18.4: бренд LIVSI в разметке для Яндекса и Google — Россия и Казахстан."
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
    green "Файлы возвращены к состоянию обновления 18.3 (ссылка на Л’Этуаль в настройках остаётся — в 18.3 она просто не используется)."
    ;;

*)
    die "неизвестный режим: $MODE (check | install | chek | keys | sdacha | switch | status | rollback)"
    ;;
esac
exit 0
__PAYLOAD_BELOW__
H4sIAG4fGGsC/+y9e3Mb15Uvmr/1KVqIxgAsvEi9QVEyI0u2JrKlEeXMpCgGbgJNEiEIwGiAFC2x
So84Tsq+cez4nMnkTOLYyTk5VVNzh5LFmHqQqvL9AuRXyBe49yPc31pr7+7dLzwk2ZM5kRJLJLB7
936svfZ6/lahWCi+csm+9rpj15zOd76RPyX5k/RvqXTosP8zfT5WGh8b/4517Tvfwp+e27U7eP13
/jb/jB+3lrv1ZWdy7NiJo8cOjx8/Ml44fPjw2InDx/d958Wf/+P/FIp2u108V2/Yy06zW7xkLzhu
cdrpduvNBbfQXmw/p/N/9PDhhPN/5FBpfPw7Y/jnaGns2KES2o0dOXp47DtW6ds8/51Wq9uv3aDv
/4v+OXkae7xvXxPb77btqmNNtdtXNTlcZXKY2Lev54a+mO61261O9+obraazdq7uNGoTXqM3WjWn
4V5VROR/fsleo2fdqz+wu/Lp9+zqklM72+wty+9e91PVbr3VdNW/oS/PtTrL7tUzreU2Xk79fd9Z
+4Hd6DmD2l1qYIKLrQYuukFNp52GU+0OanXFuQbicexh2p1vtnuDO2wtLDSS5tGsOh2syflm1+nY
1a77j/XuIn+X1L7Lza6+brtxzd5sdevz9aotK23+FmrIRMB/h76Yri46y3ZgAmrjBjc8uzzn1GpO
Tb4a3J5mMLjVtBNHMDEN3+rWG/VuHfN6zekmNI8fmiJ8IlpMt1FfaNLnCa3OV2ltX3c6rXpVD+t8
o9FbrjftruM1e7273Jjudvi07Cu+/PI+62Vr97e7G3u39m7v3dzd2X2w+3B3y9q7tbux+2Dv9u5G
AS240T/jk4f476u993e3dh/u3bHQ+u7u5t7P8eH27k7O2nsfD+xYu092d7irL9ER/bJ7H/3fpIct
+oSeuYXPH+HT2/Tk7gMLTXZoCOjqHg8An25bu493N3e39z7CA7dlSI9pKJlaq+oWS8fyNcfFouQ7
zkrdWS0s16yv/2Qdz+GdBetItmDtforR7P1fNCiMBT9S93fx3q29n2Isb7vq7nkbT2B89OotHtWt
vQ/pPfzgo70PMSDMamv3K4t+otnkLJnpJi/bhxav3Sb63kEfG9SHxR1+xX/jYzTgVcMXf7n5qTwt
E8IjmxjyDs3wffRBA919vPcBD+DO3nv8QhrWlrRSe/ABvWjvIxqqPLz7FZZyg7vYRnss6T3r7YLT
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
