<?php

use App\Models\Product;
use App\Models\Setting;
use Illuminate\Database\Migrations\Migration;
use Illuminate\Support\Facades\Schema;

/**
 * Обновление 18.6, данные.
 *
 * 1. Поиск: поисковый текст товаров пересобирается — «ё» теперь как «е».
 * 2. Срок годности: «36 месяца» → «36 месяцев» (Product::normalizeShelfLife).
 * 3. Адреса товаров-близнецов вида «…-2» (два миста с одним названием) —
 *    из названия и аромата, как у мультипенок; со старого адреса сайт сам
 *    ведёт на новый (Product::updated → SeoRedirect).
 * 4. Instagram казахстанского аккаунта @livsi_kz не показываем покупателям
 *    как соцсеть сайта (у сайта свои соцсети): переносим его в «Другие
 *    официальные страницы бренда» — он остаётся только в разметке для поиска.
 *
 * Пустой магазин (новая установка, тесты) не трогаем. Отката нет и не нужно.
 */
return new class extends Migration
{
    private const KZ_INSTAGRAM = 'https://www.instagram.com/livsi_kz/';

    public function up(): void
    {
        if (! Schema::hasTable('products') || ! Product::query()->exists()) {
            return;
        }

        $products = Product::query()->orderBy('id')->get();
        $titles = $products->countBy(fn (Product $product): string => mb_strtolower(trim((string) $product->title)));

        foreach ($products as $product) {
            $product->shelf_life = Product::normalizeShelfLife($product->shelf_life);

            $twin = ($titles[mb_strtolower(trim((string) $product->title))] ?? 0) > 1;
            if ($twin && filled($product->aroma) && preg_match('/-\d+$/', (string) $product->slug)) {
                $product->slug = Product::uniqueSlug($product->title.' '.$product->aroma, $product->id);
            }

            if ($product->isDirty()) {
                $product->save();
            } else {
                $product->rebuildSearchText();
            }
        }

        if (Schema::hasTable('settings') && rtrim(mb_strtolower(trim((string) Setting::get('instagram_url', ''))), '/') === rtrim(self::KZ_INSTAGRAM, '/')) {
            Setting::put('instagram_url', '');
            $links = array_values(array_filter(preg_split('/\s+/', (string) Setting::get('brand_links', '')) ?: []));
            if (! in_array(rtrim(self::KZ_INSTAGRAM, '/'), array_map(fn (string $url) => rtrim(mb_strtolower($url), '/'), $links), true)) {
                $links[] = self::KZ_INSTAGRAM;
            }
            Setting::put('brand_links', implode("\n", $links));
        }
    }

    public function down(): void
    {
        //
    }
};
