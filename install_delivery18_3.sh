#!/bin/bash
# =====================================================================
#  LIVSI · обновление 18.3 — SEO: дубли каталога, битые ссылки, старые адреса:
#   — каталог с фильтром (?line=, ?tab=, назначения, задачи) больше не дублирует
#     страницы в поиске: линейка склеивается со страницей /line/…, остальное — noindex;
#     у каталога и линеек свои заголовки и описания (у PRO MANICURE оно было пустым);
#   — «Битые ссылки»: остаются только адреса, которые стоит чинить (их знает поисковик,
#     по ним пришёл человек или на них ссылается наша страница); сканеры и забытые
#     дольше 90 дней адреса убираются сразу и потом каждую ночь;
#   — адреса прежней витрины (/product/skrab-dlya-tela и др.), по которым ходят
#     роботы Яндекса и Google, ведут на нынешние товары, где замены нет — в каталог;
#   — у фото товаров подписи (alt) с названием товара;
#   — автопилот прямо пишет, что старую карту сайта надо убрать в Вебмастере руками.
#  Ставится поверх обновления 18.2. Запускать от root.
#
#    bash install_delivery18_3.sh check        — только проверка, ничего не меняет
#    bash install_delivery18_3.sh              — установка (с бэкапом)
#    bash install_delivery18_3.sh rollback     — вернуть файлы из последнего бэкапа
# =====================================================================
set -uo pipefail

APP=/var/www/livsi
BACKUPS=/root/livsi-backups
MIGRATIONS=(2026_12_08_120000_seo_broken_links_cleanup_and_old_product_redirects)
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

# Файлы, которые правка меняет, и их md5 сейчас на сервере (обновление 18.2, без учёта CRLF)
CHANGED=(
  "9b5d3f63370528fc5030f0839fba1f4e app/Http/Controllers/CatalogController.php"
  "41db7f323ca416efbb1906ba5b21dd66 app/Seo/Autopilot.php"
  "df6ab2a383dfc232bd961eed064ad4eb app/Seo/MissingPages.php"
  "23b50789105cc36d6e0da04722ea7eab resources/views/catalog/index.blade.php"
  "57d50f0621040507b2f7f1b73754f5da resources/views/catalog/line.blade.php"
  "27fb1d12cf42fd6dab9ee0754227d136 resources/views/catalog/show.blade.php"
  "3e7b77e53ae5366b2389a488f5fc3e59 resources/views/components/product-card.blade.php"
  "dd1c6fd87696fb168d6962d4b6d9a3ac tests/Feature/CatalogSeoTest.php"
  "57f02da3b0d5ca16f9a2e62816ec3b8a tests/Feature/SeoAutopilotTest.php"
)
# Новые файлы правки (скрипты страницы те же, что в 18.2, — для проверки, что они на месте)
ADDED=(
  "database/migrations/2026_12_08_120000_seo_broken_links_cleanup_and_old_product_redirects.php"
  "tests/Feature/SeoCleanupTest.php"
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
    [ "$bad" -eq 0 ] || die "файлы на сервере не такие, как после обновления 18.2. Если 18.2 ещё не ставили — сначала поставьте его (install_delivery18_2.sh), потом это. Иначе их поменял разработчик: ничего не тронуто, пришлите этот вывод — пересоберу правку."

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
        || [ "${fav%% *}" != "200" ] || [ "${fav##* }" -lt 1000 ] || [ "$fsvg" != "200" ] || [ "$f120" != "200" ] \
        || ! art delivery:mode >/dev/null 2>&1 || ! art analytics:token >/dev/null 2>&1 || ! art seo:weekly --print >/dev/null 2>&1; then
        red "сайт отвечает не так — возвращаю файлы"
        restore_files "$BK"
        smoke || true
        die "установка отменена, файлы возвращены. Бэкап: $BK"
    fi
    scheduler_note

    echo
    green "ГОТОВО. Обновление 18.3: дубли каталога закрыты, «Битые ссылки» почищены, старые адреса ведут на товары."
    echo "Бэкап: $BK"
    echo "Переадресации со старых адресов — в админке: «Аналитика сайта» → «Переадресации». Список битых ссылок теперь чистится каждую ночь."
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
    green "Файлы возвращены к состоянию обновления 18.2 (переадресации со старых адресов остаются — они работают и в 18.2)."
    ;;

*)
    die "неизвестный режим: $MODE (check | install | chek | keys | sdacha | switch | status | rollback)"
    ;;
esac
exit 0
__PAYLOAD_BELOW__
H4sIAAEXGGsC/+y963Icx5Uu6t+M0DuUYG53t9QX3HhRkyBFkZRFmyI5BOUZB4jp3UAXgDYa3a2+
EIQERFCSPbKPPJal8T4z2zO2x/aO8Y5w7BiQIizwBkbovAD5Cn6Bcx7hfGutzKrMqqzqbpCW5TEw
Y6q7uiozK3PlynX9VrFULL16pXrzDb9a8ztf+5P8jctf0n/Hx6emws90fWJ8cmLia97Nr30Jf/1u
r9pB91/76/ybPOat9epr/szEsVeOHpseP/rK0eL0K0cmjh8/9LWDv//6f8VStd0uvdHrtUtnW81e
p9Vo+J1u6Wy1V220lsNLxfZK+1n2/9Hp6aT9f/TI0aNfmzgyNX50fGJqYgrXJ8cnJia/5o1/mfu/
02r10u4b9Ptf6N/J01jYQ4ea1TW/264u+t6Zdvs6kcN1gxxOHDrU78pPb7ZqfqN7/UqnVesv9k4E
12f9zo36ot+9rijnb/p+Z0N+vtBo9NfqzWrPl4av+m/3/S6ePbTYqHa7XozWPP9mz2/W8Etw6dC7
hzz8tfsLjfqit9RvLvbqraZXb9b8m1nVoHe4Ix9yfK88QX+H36bBeDOeObZyeanTWlOPZoNHTwRP
1Ze8rDxZONWoN33vG9/w9PdedcF7cWbGy2RyRj/01/F7/U4T/6nVO/5iL2ih32m83upgAP5yq7OR
nctQkxlv5pRn9jGfMwawdcg5Fup7hvpud1qx7g+3+512q+t38bb6AX3phHVnt9XB6PRvOfvHw/zC
M95atbe44hm3Rbqjv7nMQqu2kcl7mSXQT2ae3onGVuiu1puZvOP+tWqzvtjv+PRMGxPFn8Pn9M+F
4Ld4IzV/qdpv9OiZZr/RsG/YOnHI+s6zx29Ea0b3u95jHysnS5b3psYnIhO45VrFwzRBPXNp5EI2
Zwy4VPKe/PzJ9tP3n2w/efBk78ln3tP3vKfff7L75MHTHz99/+ktXHvo/fHWz7wnd3HpY+/JY1zZ
ffrek/tPtnHt6QdPbtOtZe+L35+mAc4sdfzuyhcP5MY7aHjv6a2nHz/Zefo+muYWt588Qgv/8PQD
axQP0OejJztP7qHl3Tw1B9KbafrrXzzIe/hl+8nn9O/TD3EPPY+h7Hq4to2B0dVdHiX397735A9P
djwaovFiT+7QeG9hxJ/RS5md43X2aHC4986TnaL35FN63R1q4MltjBht/Sc65UuYH/qAq3+gprnZ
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
