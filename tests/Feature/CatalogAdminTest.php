<?php

namespace Tests\Feature;

use App\Filament\Resources\Products\Pages\CreateProduct;
use App\Filament\Resources\Products\Pages\EditProduct;
use App\Filament\Resources\Products\Pages\ListProducts;
use App\Models\Product;
use App\Models\ProductLine;
use App\Models\ProductVariant;
use App\Models\StockQuota;
use App\Models\User;
use App\Services\SiteStockService;
use App\Support\ImageDerivatives;
use App\Support\Media;
use Database\Seeders\CatalogSeeder;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\File;
use Illuminate\Support\Facades\Storage;
use Livewire\Livewire;
use Tests\TestCase;

/**
 * ТЗ «Каталог» (обновление 19): Товары / Цены / Остатки в одной базе.
 *
 * Товар сохраняется и сразу публикуется; артикул попадает в «Цены» и
 * «Остатки»; правка описания не трогает цену и остаток; набор виден во всех
 * своих линейках; без цены или без остатка купить нельзя.
 */
class CatalogAdminTest extends TestCase
{
    use RefreshDatabase;

    protected function setUp(): void
    {
        parent::setUp();

        $this->seed(CatalogSeeder::class);
        $this->actingAs(User::factory()->create(['is_admin' => true]));
    }

    public function test_list_shows_article_line_price_discount_stock_and_status(): void
    {
        $product = Product::where('slug', 'skrab-dlya-tela')->firstOrFail();
        $variant = $product->defaultVariant();
        $variant->applyPricing(129000, ProductVariant::DISCOUNT_PERCENT, 10, null);
        $variant->save();

        Livewire::test(ListProducts::class)
            ->assertSee($product->title)
            ->assertSee($variant->sku)
            ->assertSee('−10 %')
            ->assertSee('1 161')
            ->assertSee('В продаже');

        $this->get('/admin/products')->assertOk()->assertSee($variant->sku);
        $this->get('/admin/catalog/prices')->assertNotFound();
    }

    public function test_new_product_is_published_and_its_article_appears_in_the_list(): void
    {
        $line = ProductLine::where('code', 'warm')->firstOrFail();

        Livewire::test(CreateProduct::class)
            ->fillForm([
                'sku' => 'TestFoam100',
                'sort' => 5,
                'line_ids' => [$line->id],
                'title' => 'Тестовая пенка',
                'volume_ml' => 100,
                'shelf_life_years' => 1.5,
                'length_cm' => '4.5',
                'width_cm' => '4.5',
                'height_cm' => '16',
                'weight_g' => 140,
            ])
            ->call('create')
            ->assertHasNoFormErrors();

        $product = Product::where('title', 'Тестовая пенка')->firstOrFail();
        $variant = $product->variants()->sole();

        $this->assertTrue($product->is_active);
        $this->assertNotNull($product->published_at);
        $this->assertSame($line->id, $product->product_line_id);
        $this->assertSame('1,5 года', $product->shelf_life);
        $this->assertSame(['TestFoam100', 0, 100, 45, 160, 140, true], [$variant->sku, $variant->price, $variant->volume_ml, $variant->length_mm, $variant->height_mm, $variant->weight_g, $variant->dimensions_verified]);
        $this->assertSame(0, $variant->quota->available());

        // Без цены товар на сайте виден, но купить его нельзя.
        $this->get('/product/'.$product->slug)->assertOk()->assertSee('Нет в наличии');
        Livewire::test(ListProducts::class)->assertSee('TestFoam100')->assertSee('Нет цены');
    }

    public function test_new_product_can_get_price_discount_and_stock_right_away(): void
    {
        Livewire::test(CreateProduct::class)
            ->fillForm(['sku' => 'TestCream50', 'title' => 'Тестовый крем', 'price_rub' => '450', 'discount_value' => '50', 'discount_kind' => 'amount', 'stock' => '5'])
            ->call('create')
            ->assertHasNoFormErrors();

        $variant = ProductVariant::where('sku', 'TestCream50')->sole();
        $this->assertSame([40000, 45000, 'amount', 5000, 5], [$variant->price, $variant->compare_at_price, $variant->discount_kind, $variant->discount_value, $variant->available()]);
        $this->get('/product/'.$variant->product->slug)->assertOk()->assertSee('Добавить в корзину')->assertSee('450');
    }

    /** Файлов фото в тестах на диске нет — так проверяется, что фото без найденного файла не пропадают. */
    public function test_editing_a_description_keeps_price_stock_variants_and_photos(): void
    {
        $product = Product::where('slug', 'skrab-dlya-tela')->firstOrFail();
        $variant = $product->defaultVariant();
        $before = [$variant->price, $variant->quota->allocated, $product->variants()->count(), ProductVariant::count(), $product->images()->pluck('path')->all()];
        $this->assertNotEmpty($before[4]);

        Livewire::test(EditProduct::class, ['record' => $product->getRouteKey()])
            ->assertFormSet(['sku' => $variant->sku])
            ->fillForm(['short_description' => 'Новое описание'])
            ->call('save')
            ->assertHasNoFormErrors();

        $variant->refresh();
        $this->assertSame('Новое описание', $product->fresh()->short_description);
        $this->assertSame($before, [$variant->price, $variant->quota->allocated, $product->variants()->count(), ProductVariant::count(), $product->images()->pluck('path')->all()]);
    }

    public function test_photo_order_from_the_editor_sets_the_main_photo(): void
    {
        Storage::fake('public_images');
        Storage::disk('public_images')->put('img/catalog/a.jpg', 'a');
        Storage::disk('public_images')->put('img/catalog/b.jpg', 'b');
        $product = Product::where('slug', 'skrab-dlya-tela')->firstOrFail();

        Livewire::test(EditProduct::class, ['record' => $product->getRouteKey()])
            ->fillForm(['photos' => ['img/catalog/b.jpg', 'img/catalog/a.jpg']])
            ->call('save')
            ->assertHasNoFormErrors();

        $images = $product->fresh()->images;
        $this->assertSame(['img/catalog/b.jpg', 'img/catalog/a.jpg'], $images->pluck('path')->all());
        $this->assertSame('img/catalog/b.jpg', $product->fresh()->primaryImage()->path);
    }

    public function test_bundle_is_shown_in_every_selected_line_and_a_product_gets_one_line(): void
    {
        $product = Product::where('slug', 'skrab-dlya-tela')->firstOrFail();
        $fresh = ProductLine::where('code', 'fresh')->firstOrFail();
        $warm = ProductLine::where('code', 'warm')->firstOrFail();

        Livewire::test(EditProduct::class, ['record' => $product->getRouteKey()])
            ->fillForm(['is_bundle' => false, 'line_ids' => [$warm->id, $fresh->id]])
            ->call('save')
            ->assertHasFormErrors(['line_ids']);

        Livewire::test(EditProduct::class, ['record' => $product->getRouteKey()])
            ->fillForm(['is_bundle' => true, 'line_ids' => [$warm->id, $fresh->id]])
            ->call('save')
            ->assertHasNoFormErrors();

        $this->get('/line/fresh')->assertOk()->assertSee($product->title);
        $this->get('/line/warm')->assertOk()->assertSee($product->title);
        $this->get('/catalog?line=fresh')->assertOk()->assertSee($product->title);
    }

    public function test_recommendations_take_other_products_without_repeats(): void
    {
        $product = Product::where('slug', 'skrab-dlya-tela')->firstOrFail();
        [$first, $second] = Product::whereKeyNot($product->id)->orderBy('id')->limit(2)->get()->all();

        Livewire::test(EditProduct::class, ['record' => $product->getRouteKey()])
            ->fillForm(['rec_1' => $product->id])
            ->call('save')
            ->assertHasFormErrors(['rec_1']);

        Livewire::test(EditProduct::class, ['record' => $product->getRouteKey()])
            ->fillForm(['rec_1' => $first->id, 'rec_2' => $first->id])
            ->call('save')
            ->assertHasFormErrors(['rec_2']);

        Livewire::test(EditProduct::class, ['record' => $product->getRouteKey()])
            ->fillForm(['rec_1' => $second->id, 'rec_2' => $first->id])
            ->call('save')
            ->assertHasNoFormErrors();

        $product->refresh();
        $this->assertFalse($product->auto_recommendations);
        $this->assertSame([$second->id, $first->id], $product->recommendedProducts()->pluck('id')->all());
    }

    public function test_smaller_priority_goes_first_in_the_catalog(): void
    {
        $last = Product::active()->orderByDesc('sort')->orderByDesc('title')->firstOrFail();
        $first = Product::active()->orderBy('sort')->orderBy('title')->firstOrFail();

        $this->get('/catalog')->assertOk()->assertSeeInOrder([$first->title, $last->title]);

        $last->update(['sort' => 0]);
        $first->update(['sort' => 500]);

        $this->get('/catalog')->assertOk()->assertSeeInOrder([$last->title, $first->title]);
    }

    public function test_mass_edit_saves_price_percent_discount_and_stock_only_for_changed_rows(): void
    {
        $variant = Product::where('slug', 'skrab-dlya-tela')->firstOrFail()->defaultVariant();
        $variant->quota->update(['allocated' => 25, 'reserved' => 3, 'sold' => 2]);
        $other = ProductVariant::whereKeyNot($variant->id)->firstOrFail();
        $otherState = [$other->price, $other->compare_at_price, $other->quota?->allocated];

        Livewire::test(ListProducts::class)
            ->call('startEditing')
            ->assertSet("values.{$variant->id}.stock", '20')
            ->set("values.{$variant->id}.price", '-5')
            ->set("values.{$variant->id}.stock", '1.5')
            ->call('save')
            ->assertHasErrors(["values.{$variant->id}.price", "values.{$variant->id}.stock"])
            ->set("values.{$variant->id}.price", '1 290')
            ->set("values.{$variant->id}.discount", '10')
            ->set("values.{$variant->id}.kind", 'percent')
            ->set("values.{$variant->id}.stock", '7')
            ->call('save')
            ->assertHasNoErrors()
            ->assertSet('editing', false);

        $variant->refresh();
        $quota = StockQuota::where('product_variant_id', $variant->id)->sole();
        $this->assertSame([116100, 129000, 'percent', 10], [$variant->price, $variant->compare_at_price, $variant->discount_kind, $variant->discount_value]);
        $this->assertSame([12, 3, 2, 7], [$quota->allocated, $quota->reserved, $quota->sold, $quota->available()]);
        $this->assertDatabaseHas('stock_quota_movements', ['stock_quota_id' => $quota->id, 'type' => 'adjust', 'qty' => -13]);
        $other->refresh();
        $this->assertSame($otherState, [$other->price, $other->compare_at_price, $other->quota?->allocated]);
    }

    public function test_discount_in_rubles_must_be_less_than_the_price(): void
    {
        $variant = Product::where('slug', 'skrab-dlya-tela')->firstOrFail()->defaultVariant();

        Livewire::test(ListProducts::class)
            ->call('startEditing')
            ->set("values.{$variant->id}.price", '1290')
            ->set("values.{$variant->id}.kind", 'amount')
            ->set("values.{$variant->id}.discount", '1290')
            ->call('save')
            ->assertHasErrors(["values.{$variant->id}.discount"])
            ->set("values.{$variant->id}.discount", '90,50')
            ->call('save')
            ->assertHasNoErrors();

        $variant->refresh();
        $this->assertSame([119950, 129000, 'amount', 9050], [$variant->price, $variant->compare_at_price, $variant->discount_kind, $variant->discount_value]);
        $this->get('/product/skrab-dlya-tela')->assertOk()->assertSee('1 199,50')->assertSee('1 290');
        $this->get('/yml.xml')->assertOk()->assertSee('<oldprice>1290</oldprice>', false);
    }

    public function test_bulk_discount_for_selected_rows_with_last_day(): void
    {
        $ids = Product::whereIn('slug', ['skrab-dlya-tela', 'multipenka-dlya-ruk-i-stop'])->get()->map(fn (Product $p) => (string) $p->defaultVariant()->id)->all();
        $until = now('Europe/Moscow')->addDays(3)->toDateString();
        $before = ProductVariant::whereIn('id', $ids)->pluck('price', 'id');

        Livewire::test(ListProducts::class)
            ->set('selected', $ids)
            ->set('bulkKind', 'discount_percent')
            ->set('bulkValue', '15')
            ->set('bulkUntil', $until)
            ->call('applyBulk')
            ->assertSet('editing', true)
            ->call('save')
            ->assertHasNoErrors();

        foreach (ProductVariant::whereIn('id', $ids)->get() as $variant) {
            $this->assertSame($before[$variant->id], $variant->compare_at_price);
            $this->assertSame(ProductVariant::salePrice($before[$variant->id], 'percent', 15), $variant->price);
            $this->assertSame($until, $variant->discount_until->toDateString());
        }
    }

    public function test_discount_ends_by_itself_after_its_last_day(): void
    {
        $variant = Product::where('slug', 'skrab-dlya-tela')->firstOrFail()->defaultVariant();
        $variant->applyPricing(30000, ProductVariant::DISCOUNT_PERCENT, 15, now('Europe/Moscow')->subDay()->toDateString());
        $variant->save();
        $running = Product::where('slug', 'multipenka-dlya-ruk-i-stop')->firstOrFail()->defaultVariant();
        $running->applyPricing(30000, ProductVariant::DISCOUNT_PERCENT, 15, now('Europe/Moscow')->toDateString());
        $running->save();

        $this->artisan('catalog:end-discounts')->assertSuccessful();

        $variant->refresh();
        $running->refresh();
        $this->assertSame([30000, null, null], [$variant->price, $variant->compare_at_price, $variant->discount_kind]);
        $this->assertSame([25500, 30000], [$running->price, $running->compare_at_price]);
    }

    public function test_editor_sets_price_discount_and_stock_and_keeps_them_when_untouched(): void
    {
        $product = Product::where('slug', 'skrab-dlya-tela')->firstOrFail();
        $variant = $product->defaultVariant();

        Livewire::test(EditProduct::class, ['record' => $product->getRouteKey()])
            ->fillForm(['price_rub' => '500', 'discount_value' => '95', 'discount_kind' => 'percent'])
            ->call('save')
            ->assertHasFormErrors(['discount_value']);

        Livewire::test(EditProduct::class, ['record' => $product->getRouteKey()])
            ->fillForm(['price_rub' => '500', 'discount_value' => '20', 'discount_kind' => 'percent', 'stock' => '12'])
            ->call('save')
            ->assertHasNoFormErrors();

        $variant->refresh();
        $this->assertSame([40000, 50000, 12], [$variant->price, $variant->compare_at_price, $variant->available()]);

        // Кто-то поменял остаток в списке, пока карточка была открыта: правка описания его не затирает.
        $page = Livewire::test(EditProduct::class, ['record' => $product->getRouteKey()])
            ->assertFormSet(['price_rub' => '500', 'discount_value' => '20', 'stock' => '12']);
        app(SiteStockService::class)->setAvailable($variant->id, 30, 'тест');
        $page->fillForm(['short_description' => 'Новое'])->call('save')->assertHasNoFormErrors();

        $variant->refresh();
        $this->assertSame([40000, 30], [$variant->price, $variant->available()]);
    }

    public function test_photos_from_the_admin_get_light_copies(): void
    {
        if (! ImageDerivatives::available()) {
            $this->markTestSkipped('нет GD с WebP');
        }
        $public = sys_get_temp_dir().'/livsi-public-'.uniqid();
        File::ensureDirectoryExists($public.'/img/catalog');
        app()->usePublicPath($public);
        $image = imagecreatetruecolor(1800, 2400);
        imagefill($image, 0, 0, (int) imagecolorallocate($image, 200, 220, 90));
        imagepng($image, $public.'/img/catalog/big.png');
        Product::where('slug', 'skrab-dlya-tela')->firstOrFail()->images()->create(['path' => 'img/catalog/big.png', 'sort' => 99]);
        Media::flush();

        $this->artisan('images:optimize')->assertSuccessful();

        Media::flush();
        $this->assertTrue(Media::has('img/catalog/big.png'));
        $this->assertStringContainsString('img/derived/catalog/big-800.webp', Media::src('img/catalog/big.png', 800));
        $this->assertFileExists($public.'/img/derived/catalog/big-400.webp');
        File::deleteDirectory($public);
        Media::flush();
    }

    public function test_product_is_buyable_only_with_price_and_stock(): void
    {
        $product = Product::where('slug', 'skrab-dlya-tela')->firstOrFail();
        $variant = $product->defaultVariant();
        $product->variants()->whereKeyNot($variant->id)->update(['is_active' => false]);
        $product->variants()->whereKeyNot($variant->id)->each(fn (ProductVariant $other) => $other->quota?->update(['allocated' => 0, 'reserved' => 0, 'sold' => 0]));

        $variant->quota->update(['allocated' => 10, 'reserved' => 0, 'sold' => 0]);
        $this->assertTrue($product->fresh()->isAvailable());

        $variant->update(['price' => 0]);
        $this->assertFalse($product->fresh()->isAvailable());

        $variant->update(['price' => 99000]);
        $variant->quota->update(['allocated' => 0]);
        $this->assertFalse($product->fresh()->isAvailable());
        $this->get('/product/'.$product->slug)->assertOk()->assertSee('Нет в наличии');
    }

    public function test_shelf_life_years_read_as_russian_text(): void
    {
        $this->assertSame(['1 год', '1,5 года', '3 года', '5 лет'], array_map(Product::shelfLifeText(...), [1.0, 1.5, 3.0, 5.0]));
        $this->assertSame([2.0, 3.0, 1.5], [Product::shelfLifeYearsFromText('24 месяца'), Product::shelfLifeYearsFromText('3 года'), Product::shelfLifeYearsFromText('18 мес.')]);
    }
}
