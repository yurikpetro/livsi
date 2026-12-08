<?php

namespace Tests\Feature;

use App\Models\MissingPage;
use App\Models\Product;
use App\Models\ProductLine;
use App\Models\SeoRedirect;
use App\Seo\MissingPages;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Tests\TestCase;

/**
 * Обновление 18.3: в «Битых ссылках» только то, что стоит чинить; каталог
 * с фильтрами не плодит дубли в поиске; у линеек заголовок и описание для поиска.
 */
class SeoCleanupTest extends TestCase
{
    use RefreshDatabase;

    private const BROWSER = 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0 Safari/537.36';

    protected function setUp(): void
    {
        parent::setUp();
        config(['app.url' => 'https://livsi.shop']);
    }

    public function test_only_links_worth_fixing_get_into_the_list(): void
    {
        // Сканеры: перебирают адреса без ссылок, подставляют чужой или наш «адрес-матрёшку».
        foreach ([['/contact', null], ['/health', null], ['/kontakty', null], ['/server/php', 'https://www.livsi.shop//plugins/server/php/'],
            ['/uploads', 'binance.com'], ['/feed', 'http://www.dataslug.com/'], ['/id_rsa', null], ['/gemfile', null]] as [$path, $referer]) {
            $this->assertFalse(MissingPages::worthFixing($path, $referer), $path);
        }
        // Стоит чинить: старый адрес товара, пришли из поиска или соцсети, ведёт наша страница, знает робот Яндекса.
        $this->assertTrue(MissingPages::worthFixing('/product/skrab-dlya-tela', 'https://livsi.shop/'));
        $this->assertTrue(MissingPages::worthFixing('/product/skrab-dlya-tela'));
        $this->assertTrue(MissingPages::worthFixing('/shampuni', 'https://yandex.ru/search/?text=livsi'));
        $this->assertTrue(MissingPages::worthFixing('/akcii', 'https://vk.com/livsi'));
        $this->assertTrue(MissingPages::worthFixing('/akcii', 'https://livsi.shop/catalog'));
        $this->assertTrue(MissingPages::worthFixing('/kontakty', null, searchBot: true));

        $this->withHeader('User-Agent', self::BROWSER)->get('/contact')->assertNotFound();
        $this->withHeader('User-Agent', self::BROWSER)->get('/health')->assertNotFound();
        $this->withHeader('User-Agent', 'Mozilla/5.0 (compatible; YandexBot/3.0; +http://yandex.com/bots)')->get('/kontakty')->assertNotFound();
        $this->withHeader('User-Agent', self::BROWSER)->get('/product/staryy-tovar')->assertNotFound();

        $this->assertSame(['/kontakty', '/product/staryy-tovar'], MissingPage::query()->orderBy('path')->pluck('path')->all());
        $this->assertSame(1, MissingPage::query()->where('path', '/kontakty')->value('bot_hits'));
    }

    public function test_cleanup_leaves_real_broken_links_and_drops_scanners_and_forgotten_ones(): void
    {
        foreach ([
            ['/server/php', 'https://www.livsi.shop//plugins/server/php/', 0],
            ['/contact', null, 0],
            ['/composer.lock', null, 0],
            ['/product/skrab-dlya-tela', 'https://livsi.shop/', 0],
            ['/shampuni', 'https://yandex.ru/', 0],
            ['/product/davno-zabytyy', null, 120],
        ] as [$path, $referer, $daysAgo]) {
            MissingPage::create(['path' => $path, 'hits' => 3, 'last_referer' => $referer, 'last_seen_at' => now()->subDays($daysAgo)]);
        }

        $this->assertSame(4, MissingPages::purgeUnworthy());
        $this->assertSame(['/product/skrab-dlya-tela', '/shampuni'], MissingPage::query()->orderBy('path')->pluck('path')->all());
    }

    public function test_update_sends_old_showcase_addresses_to_current_products(): void
    {
        $gel = Product::create(['slug' => 'keratoliticheskiy-gel', 'title' => 'Кератолитический гель', 'is_active' => true, 'sort' => 1]);
        Product::create(['slug' => 'krem-dlia-ruk-i-nog', 'title' => 'Крем для рук и ног', 'is_active' => true, 'sort' => 2]);
        Product::create(['slug' => 'nabor-chistota-i-myagkost', 'title' => 'Набор', 'is_active' => true, 'sort' => 3]); // снова есть — не трогаем
        SeoRedirect::create(['from_path' => '/product/skrab-dlya-tela', 'to_url' => '/product/krem-dlia-ruk-i-nog']); // задано руками
        MissingPage::create(['path' => '/phpinfo2', 'hits' => 9, 'last_seen_at' => now()]);

        $migration = require database_path('migrations/2026_12_08_120000_seo_broken_links_cleanup_and_old_product_redirects.php');
        $migration->up();
        $migration->up(); // повторный запуск ничего не ломает

        $this->get('/product/keratoliticheskiy-gel-dlya-stop')->assertStatus(301)->assertRedirect(route('catalog.show', $gel, false));
        $this->get('/product/krem-dlya-ruk-i-stop-25-urea')->assertRedirect('/product/krem-dlia-ruk-i-nog');
        $this->get('/product/multipenka-dlya-ruk-i-stop')->assertRedirect('/catalog'); // мультипенки в этой базе нет
        $this->get('/product/skrab-dlya-tela')->assertRedirect('/product/krem-dlia-ruk-i-nog');
        $this->get('/product/nabor-chistota-i-myagkost')->assertOk();
        $this->assertSame(0, MissingPage::query()->count());
    }

    public function test_filtered_catalog_is_not_a_second_copy_in_search(): void
    {
        $fresh = ProductLine::query()->updateOrCreate(['code' => 'fresh'], ['title' => 'FRESH', 'is_active' => true]);
        Product::create(['slug' => 'multipenka', 'title' => 'Очищающая мультипенка', 'product_line_id' => $fresh->id, 'is_active' => true, 'sort' => 1]);

        $all = $this->get('/catalog')->assertOk()->getContent();
        $this->assertStringContainsString('<title>Каталог косметики LIVSI (Ливси) — купить в официальном магазине</title>', $all);
        $this->assertStringNotContainsString('name="robots"', $all);

        $line = $this->get('/catalog?line=fresh')->assertOk()->getContent();
        $this->assertMatchesRegularExpression('#<link rel="canonical" href="[^"]*/line/fresh">#', $line);
        $this->assertStringNotContainsString('noindex', $line);

        foreach (['/catalog?tab=new', '/catalog?tab=best'] as $url) {
            $this->assertStringContainsString('<meta name="robots" content="noindex, follow">', $this->get($url)->assertOk()->getContent(), $url);
        }
        $this->assertStringContainsString('<title>Новинки — каталог косметики LIVSI</title>', $this->get('/catalog?tab=new')->getContent());
    }

    public function test_line_page_has_a_search_title_and_never_an_empty_description(): void
    {
        $line = ProductLine::query()->updateOrCreate(['code' => 'pro-manicure-pedicure'], ['title' => 'PRO MANICURE / PEDICURE', 'description' => null, 'seo_title' => null, 'seo_description' => null, 'is_active' => true]);
        Product::create(['slug' => 'remuver', 'title' => 'Ремувер для кутикулы', 'product_line_id' => $line->id, 'is_active' => true, 'sort' => 1]);
        Product::create(['slug' => 'penka', 'title' => 'Кератолитическая пенка', 'product_line_id' => $line->id, 'is_active' => true, 'sort' => 2]);

        $page = $this->get('/line/pro-manicure-pedicure')->assertOk();
        $page->assertSee('<title>Линейка PRO MANICURE / PEDICURE — косметика LIVSI, купить в официальном магазине</title>', false);
        $page->assertSee('<meta name="description" content="Линейка PRO MANICURE / PEDICURE от LIVSI. В линейке: ремувер для кутикулы, кератолитическая пенка. Официальный магазин LIVSI, доставка по всей России.">', false);
    }
}
