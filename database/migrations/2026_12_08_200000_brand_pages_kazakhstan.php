<?php

use App\Models\Product;
use App\Models\Setting;
use Illuminate\Database\Migrations\Migration;
use Illuminate\Support\Facades\Schema;

/**
 * Обновление 18.5, данные: казахстанские страницы бренда LIVSI — сайт livsiprom.kz,
 * Instagram @livsi_kz и бренд в Золотом Яблоке — в разметку главной (sameAs), чтобы
 * Google и в Казахстане видел livsi.shop главным сайтом бренда.
 * Instagram ставится, только если поле пустое; ссылки дописываются к «Другим страницам»,
 * если их там ещё нет. Пустой магазин (новая установка, тесты) не трогаем.
 */
return new class extends Migration
{
    private const INSTAGRAM = 'https://www.instagram.com/livsi_kz/';

    private const PAGES = ['https://livsiprom.kz/', 'https://goldapple.kz/brands/livsi'];

    public function up(): void
    {
        if (! Schema::hasTable('settings') || ! Product::query()->exists()) {
            return;
        }
        if (trim((string) Setting::get('instagram_url', '')) === '') {
            Setting::put('instagram_url', self::INSTAGRAM);
        }
        $links = array_values(array_filter(preg_split('/\s+/', (string) Setting::get('brand_links', '')) ?: []));
        $known = array_map(fn (string $url) => rtrim(mb_strtolower($url), '/'), $links);
        foreach (self::PAGES as $page) {
            if (! in_array(rtrim(mb_strtolower($page), '/'), $known, true)) {
                $links[] = $page;
            }
        }
        Setting::put('brand_links', implode("\n", $links));
    }

    public function down(): void
    {
        // Ссылки остаются: в админке их видно и можно убрать руками.
    }
};
