<?php

namespace Tests\Feature;

use App\Filament\Pages\Catalog\CatalogPrices;
use App\Filament\Pages\Catalog\CatalogStock;
use App\Filament\Resources\Products\Pages\CreateProduct;
use App\Filament\Resources\Products\Pages\EditProduct;
use App\Filament\Resources\Products\Pages\ListProducts;
use App\Models\Product;
use App\Models\ProductLine;
use App\Models\ProductVariant;
use App\Models\StockQuota;
use App\Models\User;
use Database\Seeders\CatalogSeeder;
use Illuminate\Foundation\Testing\RefreshDatabase;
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

    public function test_list_shows_only_photo_title_article_line_and_edit(): void
    {
        $product = Product::where('slug', 'skrab-dlya-tela')->firstOrFail();

        Livewire::test(ListProducts::class)
            ->assertCanSeeTableRecords([$product])
            ->assertTableColumnExists('primary_image')
            ->assertTableColumnExists('title')
            ->assertTableColumnExists('article')
            ->assertTableColumnExists('lines')
            ->assertTableColumnDoesNotExist('is_active')
            ->assertTableColumnDoesNotExist('badge')
            ->assertSee($product->defaultVariant()->sku);
    }

    public function test_new_product_is_published_and_its_article_appears_in_prices_and_stock(): void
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
        $this->get('/admin/catalog/prices')->assertOk()->assertSee('TestFoam100');
        $this->get('/admin/catalog/stock')->assertOk()->assertSee('TestFoam100');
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

    public function test_prices_are_saved_in_rubles_and_cannot_be_negative(): void
    {
        $variant = Product::where('slug', 'skrab-dlya-tela')->firstOrFail()->defaultVariant();
        $other = ProductVariant::whereKeyNot($variant->id)->firstOrFail();
        $otherPrice = $other->price;

        Livewire::test(CatalogPrices::class)
            ->call('startEditing')
            ->set("values.{$variant->id}", '-5')
            ->call('save')
            ->assertHasErrors(["values.{$variant->id}"])
            ->set("values.{$variant->id}", '1 290,50')
            ->call('save')
            ->assertHasNoErrors()
            ->assertSet('editing', false);

        $this->assertSame(129050, $variant->fresh()->price);
        $this->assertSame($otherPrice, $other->fresh()->price);
    }

    public function test_stock_is_set_as_available_keeping_reserves_and_sales(): void
    {
        $variant = Product::where('slug', 'skrab-dlya-tela')->firstOrFail()->defaultVariant();
        $variant->quota->update(['allocated' => 25, 'reserved' => 3, 'sold' => 2]);

        Livewire::test(CatalogStock::class)
            ->call('startEditing')
            ->assertSet("values.{$variant->id}", '20')
            ->set("values.{$variant->id}", '1.5')
            ->call('save')
            ->assertHasErrors(["values.{$variant->id}"])
            ->set("values.{$variant->id}", '7')
            ->call('save')
            ->assertHasNoErrors();

        $quota = StockQuota::where('product_variant_id', $variant->id)->sole();
        $this->assertSame([12, 3, 2, 7], [$quota->allocated, $quota->reserved, $quota->sold, $quota->available()]);
        $this->assertDatabaseHas('stock_quota_movements', ['stock_quota_id' => $quota->id, 'type' => 'adjust', 'qty' => -13]);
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
