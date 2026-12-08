<?php

namespace Tests\Feature;

use App\Filament\Pages\Settings;
use App\Models\Product;
use App\Models\Setting;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Tests\TestCase;

/** Обновление 18.4: главная связывает сайт со всеми официальными страницами бренда — для России и Казахстана. */
class SeoBrandTest extends TestCase
{
    use RefreshDatabase;

    /** @return array<string, mixed> */
    private function organization(): array
    {
        preg_match('#<script type="application/ld\+json">(.+?)</script>#s', $this->get('/')->assertOk()->getContent(), $match);

        return json_decode($match[1] ?? '', true)['@graph'][0] ?? [];
    }

    public function test_home_links_every_official_brand_page_and_skips_garbage(): void
    {
        Setting::put('wildberries_url', 'https://www.wildberries.ru/seller/605601');
        Setting::put('kaspi_url', 'https://kaspi.kz/shop/info/merchant/12345/');
        Setting::put('instagram_url', '');
        Setting::put('brand_links', "https://www.letu.ru/brand/livsi\r\n\r\nне ссылка\nhttps://www.wildberries.ru/seller/605601\n  https://2gis.kz/almaty/firm/1  ");

        $this->assertSame([
            'https://www.wildberries.ru/seller/605601',
            'https://kaspi.kz/shop/info/merchant/12345/',
            'https://www.letu.ru/brand/livsi',
            'https://2gis.kz/almaty/firm/1',
        ], $this->organization()['sameAs']);
    }

    public function test_brand_names_and_countries_are_in_the_markup(): void
    {
        $organization = $this->organization();

        foreach (['LIVSI PROFESSIONAL', 'Livsi', 'ЛИВСИ', 'Ливси'] as $name) {
            $this->assertContains($name, $organization['alternateName']);
        }
        $this->assertSame(['Россия', 'Казахстан'], array_column($organization['areaServed'], 'name'));
        $this->assertArrayNotHasKey('sameAs', $organization);
        $this->assertStringContainsString('"inLanguage":"ru"', $this->get('/')->getContent());
    }

    public function test_settings_screen_keeps_the_new_brand_fields(): void
    {
        foreach (['instagram_url', 'kaspi_url', 'brand_links'] as $key) {
            $this->assertArrayHasKey($key, Settings::KEYS);
        }
    }

    public function test_update_fills_letoile_only_when_the_field_is_empty(): void
    {
        $migration = require database_path('migrations/2026_12_08_190000_brand_pages_for_search.php');

        Setting::put('brand_links', '');
        $migration->up();
        $this->assertSame('', Setting::get('brand_links'), 'в пустом магазине поле не трогаем');

        Product::create(['slug' => 'multipenka', 'title' => 'Мультипенка', 'is_active' => true, 'sort' => 1]);
        $migration->up();
        $this->assertSame('https://www.letu.ru/brand/livsi', Setting::get('brand_links'));

        Setting::put('brand_links', 'https://2gis.ru/stavropol/firm/1');
        $migration->up();
        $this->assertSame('https://2gis.ru/stavropol/firm/1', Setting::get('brand_links'));
    }
}
