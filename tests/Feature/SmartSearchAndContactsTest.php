<?php

namespace Tests\Feature;

use App\Filament\Pages\Settings;
use App\Livewire\CartDrawer;
use App\Models\Cart;
use App\Models\Product;
use App\Models\ProductVariant;
use App\Models\SeoRedirect;
use App\Models\Setting;
use App\Services\CartService;
use App\Support\SmartSearch;
use Database\Seeders\CatalogSeeder;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Str;
use Livewire\Livewire;
use Tests\TestCase;

/**
 * Обновление 18.6: умный поиск, срок годности, «Добавлено в корзину»,
 * пробелы в заголовках, контакты и соцсети из админки.
 */
class SmartSearchAndContactsTest extends TestCase
{
    use RefreshDatabase;

    protected function setUp(): void
    {
        parent::setUp();

        $this->seed(CatalogSeeder::class);
    }

    /** @return list<string> адреса найденных товаров */
    private function found(string $q): array
    {
        $html = $this->get('/catalog?q='.urlencode($q))->assertOk()->getContent();
        preg_match_all('~/product/([a-z0-9-]+)~', $html, $matches);

        return array_values(array_unique($matches[1]));
    }

    public function test_any_form_of_a_word_finds_the_product(): void
    {
        Product::where('slug', 'skrab-dlya-tela')->firstOrFail()->update(['short_description' => 'Питательный крем с мочевиной']);

        $this->assertContains('skrab-dlya-tela', $this->found('мочевина'));
        $this->assertContains('skrab-dlya-tela', $this->found('мочевиной'));
        // Urea в названии — та же мочевина.
        $this->assertContains('krem-dlya-ruk-i-stop-25-urea', $this->found('мочевина'));
    }

    public function test_effects_are_found_by_related_words(): void
    {
        // У миста в карточке «Аромат и лёгкое увлажнение».
        $this->assertContains('parfyumirovannyy-mist-dlya-tela', $this->found('увлажнение'));
        $this->assertContains('parfyumirovannyy-mist-dlya-tela', $this->found('увлажняющий'));
        $this->assertContains('parfyumirovannyy-mist-dlya-tela', $this->found('легкий'));
        $this->assertContains('krem-dlya-ruk-i-stop-25-urea', $this->found('смягчение'));
    }

    public function test_heels_find_foot_products_and_service_words_are_ignored(): void
    {
        $heels = $this->found('пятки');
        $this->assertContains('keratoliticheskiy-gel-dlya-stop', $heels);
        $this->assertContains('krem-dlya-ruk-i-stop-25-urea', $heels);
        $this->assertNotContains('skrab-dlya-tela', $heels);

        $this->assertSame($this->found('крем рук'), $this->found('крем для рук'));
        $this->assertContains('krem-dlya-ruk-i-stop-25-urea', $this->found('крем для рук'));
    }

    public function test_query_typed_in_english_layout_is_understood(): void
    {
        $this->assertSame($this->found('крем'), $this->found('rhtv'));
        $this->assertNotEmpty($this->found('rhtv'));
    }

    public function test_every_word_still_narrows_the_result(): void
    {
        $this->assertGreaterThan(count($this->found('пенка маникюр')), count($this->found('пенка')));
        $this->assertSame([], $this->found('пенка трактор'));
    }

    public function test_word_stems(): void
    {
        $this->assertSame('мочевин', SmartSearch::stem('мочевиной'));
        $this->assertSame('увлажн', SmartSearch::stem('увлажняющий'));
        $this->assertSame('увлажн', SmartSearch::stem('увлажнение'));
        $this->assertSame('пенк', SmartSearch::stem('пенка'));
        $this->assertSame('ног', SmartSearch::stem('ноги'));
        $this->assertSame('крем', SmartSearch::stem('кремом'));
        $this->assertSame('urea', SmartSearch::stem('urea'));
        $this->assertSame(['ногт', 'маникюр'], SmartSearch::variants('ногти'));
        $this->assertSame(['крем', 'рук'], SmartSearch::terms('Крем для рук'));
        $this->assertSame('крем', SmartSearch::fromLatinLayout('rhtv'));
        $this->assertNull(SmartSearch::fromLatinLayout('lv123'));
        $this->assertContains('мочевин', SmartSearch::variants('urea'));
    }

    public function test_shelf_life_is_written_correctly(): void
    {
        $this->assertSame('36 месяцев', Product::normalizeShelfLife('36 месяца'));
        $this->assertSame('24 месяца', Product::normalizeShelfLife('24 мес.'));
        $this->assertSame('21 месяц', Product::normalizeShelfLife('21 месяцев'));
        $this->assertSame('5 лет', Product::normalizeShelfLife('5 года'));
        $this->assertSame('3 года', Product::normalizeShelfLife('3 год'));
        $this->assertSame('Хранить при +5…+25 °C', Product::normalizeShelfLife('Хранить при +5…+25 °C'));
        $this->assertNull(Product::normalizeShelfLife(null));

        $product = Product::where('slug', 'skrab-dlya-tela')->firstOrFail();
        $product->update(['shelf_life' => '36 месяца']);
        $this->assertSame('36 месяцев', $product->fresh()->shelf_life);
    }

    public function test_cart_notice_reads_naturally(): void
    {
        $token = Str::random(48);
        Cart::create(['token' => $token, 'last_activity_at' => now()]);
        $variant = ProductVariant::whereHas('product', fn ($q) => $q->where('slug', 'skrab-dlya-tela'))->firstOrFail();

        Livewire::withCookie(CartService::COOKIE, $token)->test(CartDrawer::class)
            ->dispatch('cart-add', variantId: $variant->id)
            ->assertDispatched('cart-notice', message: 'Добавлено в корзину: Скраб для тела', success: true);
    }

    public function test_headings_keep_spaces_between_words(): void
    {
        $this->get('/partners')->assertOk()->assertSee('Станьте <br>партнёром <br>LIVSI', false);
        $this->get('/declarations')->assertOk()->assertSee('Декларации <br>соответствия', false);
        $this->get('/contacts')->assertOk()->assertSee('Напишите <br>нам', false);
    }

    public function test_contacts_and_socials_from_admin_appear_in_footer_and_contacts(): void
    {
        Setting::put('site_phone', '+7 928 815-51-04');
        Setting::put('telegram_url', 'https://t.me/livsi_shop');
        Setting::put('max_url', 'https://max.ru/livsi');
        Setting::put('vk_url', 'https://vk.com/livsi');
        Setting::put('instagram_url', 'https://instagram.com/livsi.professional');
        Setting::put('youtube_url', 'не ссылка');

        $home = $this->get('/')->assertOk();
        $home->assertSee('href="tel:+79288155104"', false)
            ->assertSee('+7 928 815-51-04')
            ->assertSee('https://t.me/livsi_shop', false)
            ->assertSee('https://max.ru/livsi', false)
            ->assertSee('https://vk.com/livsi', false)
            ->assertSee('Instagram*', false)
            ->assertSee('признана экстремистской')
            ->assertDontSee('не ссылка');

        $this->get('/contacts')->assertOk()
            ->assertSee('+7 928 815-51-04')
            ->assertSee('MAX')
            ->assertSee('Написать')
            ->assertSee('Открыть')
            ->assertSee('признана экстремистской');
    }

    public function test_empty_socials_are_not_shown_and_meta_note_only_with_instagram(): void
    {
        Setting::put('telegram_url', '');
        Setting::put('instagram_url', '');

        $this->get('/')->assertOk()->assertDontSee('признана экстремистской')->assertDontSee('Telegram ↗');
    }

    public function test_settings_screen_has_all_contact_fields(): void
    {
        foreach (['site_phone', 'site_email', 'telegram_url', 'whatsapp_url', 'max_url', 'vk_url', 'instagram_url', 'youtube_url', 'dzen_url', 'tiktok_url'] as $key) {
            $this->assertArrayHasKey($key, Settings::KEYS);
        }
    }

    public function test_update_fixes_shelf_life_twin_slugs_and_moves_kz_instagram(): void
    {
        $mist = Product::where('slug', 'parfyumirovannyy-mist-dlya-tela')->firstOrFail();
        $twin = $mist->replicate(['search_text']);
        $twin->slug = 'parfyumirovannyy-mist-dlya-tela-2';
        $twin->aroma = 'белый мускус';
        $twin->save();
        Product::whereKey($mist->id)->update(['shelf_life' => '36 месяца']);
        Setting::put('instagram_url', 'https://www.instagram.com/livsi_kz/');
        Setting::put('brand_links', 'https://www.letu.ru/brand/livsi');

        $migration = require database_path('migrations/2026_12_08_220000_smart_search_shelf_life_and_site_contacts.php');
        $migration->up();

        $this->assertSame('36 месяцев', $mist->fresh()->shelf_life);
        $this->assertSame('parfyumirovannyy-mist-dlya-tela', $mist->fresh()->slug);
        $this->assertSame('parfyumirovannyy-mist-dlya-tela-belyy-muskus', $twin->fresh()->slug);
        $this->assertTrue(SeoRedirect::where('from_path', '/product/parfyumirovannyy-mist-dlya-tela-2')->exists());
        $this->get('/product/parfyumirovannyy-mist-dlya-tela-2')->assertRedirect(route('catalog.show', $twin->fresh()));
        $this->assertSame('', Setting::get('instagram_url'));
        $this->assertSame("https://www.letu.ru/brand/livsi\nhttps://www.instagram.com/livsi_kz/", Setting::get('brand_links'));
    }

    public function test_products_with_the_word_in_title_or_subtitle_come_first(): void
    {
        Product::where('slug', 'skrab-dlya-tela')->firstOrFail()->update(['short_description' => 'Питательный скраб с мочевиной', 'sort' => 999]);
        Product::where('slug', 'multipenka-dlya-ruk-i-stop')->firstOrFail()->update(['composition' => 'Aqua, Hydroxyethyl Urea', 'sort' => 1]);

        $found = $this->found('мочевина');

        $this->assertContains('multipenka-dlya-ruk-i-stop', $found);
        $this->assertLessThan(array_search('multipenka-dlya-ruk-i-stop', $found), array_search('skrab-dlya-tela', $found));
        $this->assertLessThan(array_search('multipenka-dlya-ruk-i-stop', $found), array_search('krem-dlya-ruk-i-stop-25-urea', $found));
    }
}
