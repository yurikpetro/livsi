#!/bin/bash
# =====================================================================
#  LIVSI · обновление 18.6 — поиск, тексты, контакты:
#   — умный поиск: любая форма слова («мочевина» → «с мочевиной»), синонимы
#     (Urea, стопы/пятки, мозоли → кератолитики), английская раскладка, «ё» = «е»;
#   — срок годности «36 месяца» → «36 месяцев» (и дальше исправляется сам);
#   — «Добавлено в корзину: …» вместо «…добавлен в корзину»;
#   — пробелы в заголовках («Станьте партнёром», а не «Станьтепартнёром»);
#   — второй мист: адрес с ароматом вместо «…-2», со старого — переадресация;
#   — «Настройки сайта» → «Контакты и соцсети на сайте»: телефон, почта, Telegram,
#     WhatsApp, MAX, VK, Instagram (с пометкой про Meta), YouTube, Дзен, TikTok —
#     что заполнено, видно в подвале и на «Контактах»; @livsi_kz — только в разметке.
#  Ставится поверх обновления 18.5. Запускать от root.
#
#    bash install_delivery18_6.sh check        — только проверка, ничего не меняет
#    bash install_delivery18_6.sh              — установка (с бэкапом)
#    bash install_delivery18_6.sh rollback     — вернуть файлы из последнего бэкапа
# =====================================================================
set -uo pipefail

APP=/var/www/livsi
BACKUPS=/root/livsi-backups
MIGRATIONS=(2026_12_08_220000_smart_search_shelf_life_and_site_contacts)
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

# Файлы, которые правка меняет, и их md5 сейчас на сервере (обновление 18.5, без учёта CRLF)
CHANGED=(
  "23be71e6530f97a77595111313ef5b64 app/Models/Product.php"
  "c82895ef8f210ecf19e71a23f2a24bbe app/Services/CatalogQuery.php"
  "4d44335f998ad7f9abb7b5df123ae602 app/Livewire/CartDrawer.php"
  "08a34463186084d425d492a6e03697e4 app/Filament/Pages/Settings.php"
  "96522cac135abda298f05631b7a21e1b resources/views/home.blade.php"
  "63e1ac9f7dfff3d1d735a8a269ff22ea resources/views/partials/footer.blade.php"
  "051ac6322fb33c3879812627b150e475 resources/views/pages/contacts.blade.php"
  "be43392c3f01c65d61ea47a24e58fed5 resources/views/pages/checkout.blade.php"
  "08b93a34c83bb5852d11f71deeb03e1f resources/views/pages/partners.blade.php"
  "d6218f4980c00df8776db32653fe2d4a resources/views/pages/contract-manufacturing.blade.php"
  "471985b004a4f89df3ff0c2fa9e26384 resources/views/pages/declarations.blade.php"
)
# Новые файлы правки (скрипты страницы те же, что в 18.2, — для проверки, что они на месте)
ADDED=(
  "app/Support/SmartSearch.php"
  "app/Support/SiteContacts.php"
  "database/migrations/2026_12_08_220000_smart_search_shelf_life_and_site_contacts.php"
  "tests/Feature/SmartSearchAndContactsTest.php"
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
    [ "$bad" -eq 0 ] || die "файлы на сервере не такие, как после обновления 18.5. Если 18.5 ещё не ставили — сначала поставьте его (install_delivery18_5.sh), потом это. Иначе их поменял разработчик: ничего не тронуто, пришлите этот вывод — пересоберу правку."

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
    green "ГОТОВО. Обновление 18.6: умный поиск, «36 месяцев», «Добавлено в корзину», заголовки, контакты и соцсети в настройках."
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
    green "Файлы возвращены к состоянию обновления 18.5 (исправленные сроки годности и новый адрес миста в базе остаются — со старого адреса работает переадресация)."
    ;;

*)
    die "неизвестный режим: $MODE (check | install | chek | keys | sdacha | switch | status | rollback)"
    ;;
esac
exit 0
__PAYLOAD_BELOW__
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
/+vlfy//e/nfy/8m/e//Bf4QJncAmAMA
