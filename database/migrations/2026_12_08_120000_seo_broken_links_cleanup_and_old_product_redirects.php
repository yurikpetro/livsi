<?php

use App\Models\Product;
use App\Models\SeoRedirect;
use App\Seo\MissingPages;
use Illuminate\Database\Migrations\Migration;
use Illuminate\Support\Facades\Schema;

/**
 * Обновление 18.3, данные.
 *
 * 1. «Битые ссылки»: к декабрю в списке было 1703 адреса, почти все — сканеры
 *    (/phpinfo, /health, /contact, /server/php…). Остаются только адреса,
 *    которые стоит чинить (MissingPages::worthFixing).
 * 2. Адреса прежней витрины, которые помнят Яндекс и Google и по которым
 *    ходят их роботы (/product/skrab-dlya-tela и др.), ведут на нынешние
 *    товары, а где замены нет — в каталог. Если товар с таким адресом снова
 *    появится или переадресация уже задана руками — не трогаем.
 *
 * Отката нет и не нужно: переадресации работают и в 18.2.
 */
return new class extends Migration
{
    /** Прежний адрес → адрес нынешнего товара (null — в каталог). */
    private const OLD_PRODUCTS = [
        'multipenka-dlya-ruk-i-stop' => 'ochischayuschaya-multipenka-zelenyy-mango',
        'krem-dlya-ruk-i-stop-25-urea' => 'krem-dlia-ruk-i-nog',
        'keratoliticheskiy-gel-dlya-stop' => 'keratoliticheskiy-gel',
        'parfyumirovannyy-mist-dlya-tela' => 'mist-dlya-tela-i-volos',
        'skrab-dlya-tela' => null,
        'nabor-chistota-i-myagkost' => null,
    ];

    public function up(): void
    {
        if (Schema::hasTable('missing_pages')) {
            MissingPages::purgeUnworthy();
        }

        // Пустой магазин (новая установка, тесты): прежней витрины не было — нечего и переадресовывать.
        if (! Schema::hasTable('seo_redirects') || ! Schema::hasTable('products') || ! Product::query()->exists()) {
            return;
        }
        foreach (self::OLD_PRODUCTS as $old => $new) {
            $from = '/product/'.$old;
            if (Product::query()->where('slug', $old)->exists() || SeoRedirect::query()->where('from_path', $from)->exists()) {
                continue;
            }
            $live = $new !== null && Product::query()->where('slug', $new)->where('is_active', true)->exists();
            SeoRedirect::query()->create(['from_path' => $from, 'to_url' => $live ? '/product/'.$new : '/catalog']);
        }
    }

    public function down(): void
    {
        //
    }
};
