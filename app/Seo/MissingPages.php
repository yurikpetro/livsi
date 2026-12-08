<?php

namespace App\Seo;

use App\Models\MissingPage;
use App\Models\SeoRedirect;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\DB;
use Throwable;

/**
 * Запоминает адреса, на которых человек или поисковый робот получил 404, —
 * для списка «Битые ссылки» в админке.
 *
 * Пишем только то, что стоит чинить: адрес похож на страницу магазина и по нему
 * пришёл поисковый робот, человек из поиска, соцсети или маркетплейса, или на него
 * ведёт ссылка с нашей же страницы. Остальное — сканеры, которые перебирают
 * тысячи адресов в поисках дыр (/phpinfo, /.env, /contact, /health…) и
 * прикидываются браузером; к декабрю их набралось 1700 из 1703 записей.
 */
final class MissingPages
{
    /** Таблица не растёт бесконечно: новые адреса сверх этого числа не записываются. */
    public const LIMIT = 3000;

    private const JUNK = '#(^|/)(wp-|wp/|wp$|wordpress|xmlrpc|phpmyadmin|pma|cgi-bin|vendor/|\.git|\.env|\.aws|\.ssh|\.vscode|\.DS_Store|config\.|config/|backup|admin/|administrator|boaform|actuator|telescope|_ignition|autodiscover|owa/|ecp/|\.well-known/(?!security\.txt)|phpinfo|_profiler|_debugbar|debug/|elmah|server-status|server-info|nginx_status|metrics$|env$|credentials|secrets?(\.|/|$)|dockerfile|jenkinsfile|vagrantfile|docker-compose|terraform|api/|v\d/_catalog|app/etc/|symfony/|oai_config|settings\.py|local_settings|wlwmanifest|sftp|ftpconfig)|\.(php\d?|aspx?|axd|jsp|cgi|sql|bak|old|zip|tar|t?gz|rar|7z|ini|log|yml|yaml|toml|xml|env|sh|py|rb|pem|key|enc|properties|plist|tfstate|tfvars|backup|config|csv|conf|png|jpe?g|gif|webp|avif|svg|ico|css|js|map|woff2?|ttf|eot|txt|json|pdf|mp4)$#i';

    private const BOTS = '/bot|crawl|spider|slurp|yandex|google|bing|curl|wget|python|go-http|http-client|scan/i';

    /** Поисковые роботы: раз пришли по адресу, он есть в их базе — его стоит перенаправить. */
    private const SEARCH_BOTS = '/yandex(bot|mobilebot|images|market)|googlebot|bingbot|mail\.ru_bot|duckduckbot/i';

    /** Похоже на страницу: слова и цифры через дефис, без точек и подчёркиваний, не глубже пяти уровней. */
    private const PAGE_LIKE = '#^(/[\p{L}\p{N}%-]+){1,5}$#u';

    /** Начала адресов страниц магазина — нынешнего и прежнего. */
    private const SITE_PREFIXES = '#^/(product|line|catalog|magazin|nails|shop|tovar)(/|$)#';

    /** Откуда приходят люди: поисковики, соцсети, мессенджеры, маркетплейсы, свой склад. */
    private const PEOPLE_HOSTS = '/(^|\.)(yandex\.[a-z]+|ya\.ru|google\.[a-z.]+|bing\.com|mail\.ru|duckduckgo\.com|vk\.(com|ru)|ok\.ru|t\.me|telegram\.(org|me)|whatsapp\.com|instagram\.com|facebook\.com|youtube\.com|dzen\.ru|wildberries\.(ru|kz|by)|wb\.ru|ozon\.(ru|kz)|uzum\.uz|kaspi\.kz|avito\.ru|livsipro\.(ru|kz))$/i';

    /** Наши страницы, ссылка с которых на несуществующий адрес — настоящая битая ссылка. */
    private const OUR_PAGES = '#^/($|catalog|product/|line/|pro$|contacts|delivery|declarations|partners|contract-manufacturing|offer|privacy|consent|returns|cart|account|favorites|order/)#';

    /** Битая ссылка без новых заходов дольше этого — уже никому не нужна. */
    public const STALE_DAYS = 90;

    public static function record(Request $request): void
    {
        if (! in_array($request->getMethod(), ['GET', 'HEAD'], true) || $request->ajax() || $request->expectsJson()) {
            return;
        }
        $path = SeoRedirect::normalize($request->getPathInfo());
        $referer = mb_substr((string) $request->headers->get('referer'), 0, 255) ?: null;
        $searchBot = (bool) preg_match(self::SEARCH_BOTS, (string) $request->userAgent());
        if (! self::worthFixing($path, $referer, $searchBot)) {
            return;
        }

        $bot = $searchBot || preg_match(self::BOTS, (string) $request->userAgent());

        try {
            $updated = DB::table('missing_pages')->where('path', $path)->update([
                $bot ? 'bot_hits' : 'hits' => DB::raw(($bot ? 'bot_hits' : 'hits').' + 1'),
                'last_referer' => $referer ?? DB::raw('last_referer'),
                'last_seen_at' => now(),
                'updated_at' => now(),
            ]);
            if ($updated === 0 && MissingPage::query()->count() < self::LIMIT) {
                MissingPage::query()->insertOrIgnore([
                    'path' => $path,
                    'hits' => $bot ? 0 : 1,
                    'bot_hits' => $bot ? 1 : 0,
                    'last_referer' => $referer,
                    'first_seen_at' => now(),
                    'last_seen_at' => now(),
                    'created_at' => now(),
                    'updated_at' => now(),
                ]);
            }
        } catch (Throwable) {
            // Список битых ссылок не должен ломать страницу 404.
        }
    }

    /** Не ссылка, по которой приходят люди: сканер, файл, служебный адрес. */
    public static function isJunk(string $path, ?string $referer = null): bool
    {
        $path = SeoRedirect::normalize($path);
        if ($path === '/' || mb_strlen($path) > 250 || preg_match(self::JUNK, $path)
            || str_starts_with($path, '/livewire') || str_starts_with($path, '/admin')) {
            return true;
        }
        // Сканер ссылается сам на себя: «пришли с http://livsi.shop/old» на /old.
        // Человек на несуществующую страницу так не попадает.
        if ($referer !== null && parse_url($referer, PHP_URL_HOST) !== null
            && preg_replace('/^www\./', '', (string) parse_url($referer, PHP_URL_HOST)) === preg_replace('/^www\./', '', (string) parse_url((string) config('app.url'), PHP_URL_HOST))
            && SeoRedirect::normalize($referer) === $path) {
            return true;
        }

        return false;
    }

    /**
     * Стоит ли адрес места в «Битых ссылках»: похож на страницу магазина и его
     * знает поисковик, или по нему пришёл человек извне, или на него ведёт наша страница.
     */
    public static function worthFixing(string $path, ?string $referer = null, bool $searchBot = false): bool
    {
        $path = SeoRedirect::normalize($path);
        if (self::isJunk($path, $referer) || ! preg_match(self::PAGE_LIKE, $path)) {
            return false;
        }
        if ($searchBot || preg_match(self::SITE_PREFIXES, $path)) {
            return true;
        }
        $host = $referer !== null ? preg_replace('/^www\./', '', mb_strtolower((string) parse_url($referer, PHP_URL_HOST))) : '';
        if ($host === '') {
            return false;
        }
        if ($host === preg_replace('/^www\./', '', mb_strtolower((string) parse_url((string) config('app.url'), PHP_URL_HOST)))) {
            return (bool) preg_match(self::OUR_PAGES, SeoRedirect::normalize((string) $referer));
        }

        return (bool) preg_match(self::PEOPLE_HOSTS, $host);
    }

    /**
     * Оставить в списке только то, что стоит чинить: убрать сканеры и адреса,
     * по которым никто не приходил дольше STALE_DAYS дней. Возвращает, сколько убрано.
     */
    public static function purgeUnworthy(): int
    {
        $stale = now()->subDays(self::STALE_DAYS);
        $drop = MissingPage::query()->get(['id', 'path', 'last_referer', 'last_seen_at'])
            ->filter(fn (MissingPage $page): bool => ! self::worthFixing($page->path, $page->last_referer)
                || ($page->last_seen_at !== null && $page->last_seen_at->lt($stale)));
        MissingPage::query()->whereKey($drop->modelKeys())->delete();

        return $drop->count();
    }

    /** Убрать из списка то, что теперь считается мусором. Возвращает, сколько убрано. */
    public static function purgeJunk(): int
    {
        $junk = MissingPage::query()->get(['id', 'path', 'last_referer'])
            ->filter(fn (MissingPage $page): bool => self::isJunk($page->path, $page->last_referer));
        MissingPage::query()->whereKey($junk->modelKeys())->delete();

        return $junk->count();
    }
}
