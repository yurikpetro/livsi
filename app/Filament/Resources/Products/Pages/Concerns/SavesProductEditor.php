<?php

namespace App\Filament\Resources\Products\Pages\Concerns;

use App\Filament\Resources\Products\ProductResource;
use App\Filament\Resources\Products\Support\PricingInput;
use App\Models\Product;
use App\Models\ProductImage;
use App\Models\ProductVariant;
use App\Models\StockQuota;
use App\Services\SiteStockService;
use App\Support\ImageDerivatives;
use Filament\Actions\Action;
use Illuminate\Support\Arr;
use Illuminate\Validation\ValidationException;

/**
 * Общая логика редактора товара (создание и правка), ТЗ «Каталог», обновление 19.
 *
 * В форме есть поля, которых нет в таблице products: фото, линейки набора,
 * рекомендации, артикул/объём/габариты (живут в варианте по умолчанию).
 * Здесь они раскладываются по местам. «Сохранить» = опубликовать: товар сразу
 * активен; купить его можно, когда в «Ценах» есть цена, а в «Остатках» — штуки.
 */
trait SavesProductEditor
{
    /** Поля формы, которых нет в таблице products. */
    private const EDITOR_FIELDS = ['photos', 'line_ids', 'rec_1', 'rec_2', 'rec_3', 'sku', 'volume_ml', 'length_cm', 'width_cm', 'height_cm', 'weight_g',
        'price_rub', 'discount_value', 'discount_kind', 'discount_until', 'stock', 'pricing_loaded'];

    /** Поля «Цены и наличия» в форме → поля проверки PricingInput. */
    private const PRICING_FIELDS = ['price' => 'price_rub', 'discount' => 'discount_value', 'kind' => 'discount_kind', 'until' => 'discount_until', 'stock' => 'stock'];

    /** @return array<string, mixed> */
    protected function editorFill(Product $product, array $data): array
    {
        $product->loadMissing(['images', 'variants.quota', 'extraLines']);
        $variant = $product->defaultVariant();
        $manual = $product->auto_recommendations ? [] : array_values($product->recommended_product_ids ?? []);
        $pricing = PricingInput::fromVariant($variant);

        return [
            ...$data,
            'price_rub' => $pricing['price'],
            'discount_value' => $pricing['discount'],
            'discount_kind' => $pricing['kind'],
            'discount_until' => $pricing['until'] ?: null,
            'stock' => $pricing['stock'],
            'pricing_loaded' => json_encode($pricing),
            'photos' => $product->images->sortBy('sort')->pluck('path')->values()->all(),
            'line_ids' => collect([$product->product_line_id])->merge($product->extraLines->pluck('id'))->filter()->unique()->values()->all(),
            'rec_1' => $manual[0] ?? null,
            'rec_2' => $manual[1] ?? null,
            'rec_3' => $manual[2] ?? null,
            'sku' => $variant?->sku,
            'volume_ml' => $variant?->volume_ml,
            'length_cm' => self::mmToCm($variant?->length_mm),
            'width_cm' => self::mmToCm($variant?->width_mm),
            'height_cm' => self::mmToCm($variant?->height_mm),
            'weight_g' => $variant?->weight_g,
        ];
    }

    /** Колонки products из данных формы + «Сохранить = опубликовать». */
    protected function productAttributes(array $data, ?Product $product): array
    {
        $attributes = Arr::except($data, self::EDITOR_FIELDS);
        $lines = array_values(array_unique(array_map('intval', array_filter((array) ($data['line_ids'] ?? [])))));
        $recommended = array_values(array_unique(array_map('intval', array_filter([$data['rec_1'] ?? null, $data['rec_2'] ?? null, $data['rec_3'] ?? null]))));
        if ($product) {
            $recommended = array_values(array_diff($recommended, [$product->getKey()]));
        }

        return [
            ...$attributes,
            'product_line_id' => $lines[0] ?? null,
            'recommended_product_ids' => $recommended,
            // Ничего не выбрано — подбор как раньше: та же линейка, потом остальные.
            'auto_recommendations' => $recommended === [],
            'is_active' => true,
            'published_at' => $product?->published_at ?? now(),
        ];
    }

    /** Цена, скидка и остаток из формы — как в списке «Товары». */
    private function pricingRow(array $data): array
    {
        $row = [];
        foreach (self::PRICING_FIELDS as $field => $formField) {
            $row[$field] = trim((string) ($data[$formField] ?? ''));
        }
        $row['kind'] = $row['kind'] ?: ProductVariant::DISCOUNT_PERCENT;
        $row['until'] = substr($row['until'], 0, 10);
        $row['stock'] = $row['stock'] === '' ? '0' : $row['stock'];

        return $row;
    }

    /** Ошибки цены, скидки и остатка — у своих полей формы. */
    protected function validatePricing(array $data): void
    {
        $errors = [];
        foreach (PricingInput::errors($this->pricingRow($data)) as $field => $message) {
            $errors['data.'.self::PRICING_FIELDS[$field]] = $message;
        }
        if ($errors !== []) {
            throw ValidationException::withMessages($errors);
        }
    }

    /** Цена и скидка — если их поменяли в форме; остаток — если поменяли его. */
    private function savePricing(ProductVariant $variant, array $data): void
    {
        $row = $this->pricingRow($data);
        $loaded = json_decode((string) ($data['pricing_loaded'] ?? ''), true);
        $input = PricingInput::normalize($row);
        $was = is_array($loaded) ? PricingInput::normalize($loaded) : null;

        if (! $was || [$was['base'], $was['kind'], $was['value'], $was['until']] !== [$input['base'], $input['kind'], $input['value'], $input['until']]) {
            $variant->applyPricing($input['base'], $input['kind'], $input['value'], $input['until']);
            $variant->save();
        }
        if (! $was || $was['stock'] !== $input['stock']) {
            app(SiteStockService::class)->setAvailable($variant->id, $input['stock'], 'Остаток в карточке товара');
        }
    }

    /** Артикул, объём, габариты, фото, линейки набора, цена, скидка и остаток. */
    protected function saveEditorExtras(Product $product, array $data): void
    {
        $variant = $product->defaultVariant() ?? new ProductVariant(['product_id' => $product->id, 'is_default' => true, 'is_active' => true, 'price' => 0, 'sort' => 0]);

        $length = self::cmToMm($data['length_cm'] ?? null);
        $width = self::cmToMm($data['width_cm'] ?? null);
        $height = self::cmToMm($data['height_cm'] ?? null);
        $weight = filled($data['weight_g'] ?? null) ? (int) $data['weight_g'] : null;
        $volume = filled($data['volume_ml'] ?? null) ? (int) $data['volume_ml'] : null;

        $variant->fill([
            'sku' => trim((string) $data['sku']),
            'volume_ml' => $volume,
            'length_mm' => $length,
            'width_mm' => $width,
            'height_mm' => $height,
            'weight_g' => $weight,
        ]);
        // Подпись объёма на витрине («200 мл») меняем, только когда поменяли сам объём.
        if ($variant->isDirty('volume_ml') || ! $variant->exists) {
            $variant->option_volume = $volume ? $volume.' мл' : null;
        }
        // Вес и все три размера введены в карточке — это реальные замеры упаковки,
        // по ним считается доставка. Поменяли размеры — отметка обновляется.
        if ($variant->isDirty(['length_mm', 'width_mm', 'height_mm', 'weight_g']) || ! $variant->exists) {
            $variant->dimensions_verified = $length && $width && $height && $weight;
        }
        $variant->save();

        StockQuota::firstOrCreate(['product_variant_id' => $variant->id], ['allocated' => 0, 'reserved' => 0, 'sold' => 0]);
        $this->savePricing($variant, $data);

        $lines = array_values(array_unique(array_map('intval', array_filter((array) ($data['line_ids'] ?? [])))));
        $product->extraLines()->sync($product->is_bundle ? array_slice($lines, 1) : []);

        $this->syncPhotos($product, array_values(array_filter((array) ($data['photos'] ?? []))));
    }

    /** Порядок фото = порядок в форме; первое — главное. Удалённые из формы строки убираем, файлы не трогаем. */
    private function syncPhotos(Product $product, array $paths): void
    {
        $existing = $product->images()->get()->keyBy('path');

        foreach ($existing as $path => $image) {
            if (! in_array($path, $paths, true)) {
                $image->delete();
            }
        }

        foreach ($paths as $index => $path) {
            $image = $existing->get($path) ?? new ProductImage(['product_id' => $product->id, 'path' => $path]);
            $image->fill(['sort' => $index, 'is_primary' => $index === 0])->save();
            // Лёгкие WebP/JPEG-копии для витрины: без них отдаётся исходник на мегабайты.
            if (! $existing->has($path)) {
                ImageDerivatives::make($path, ImageDerivatives::PRODUCT_WIDTHS);
            }
        }

        $product->unsetRelation('images');
    }

    /** Панель внизу справа: «К списку товаров» и «Сохранить» (при выравнивании вправо Filament ставит первую кнопку крайней справа). */
    protected function getFormActions(): array
    {
        return [
            $this->getSubmitFormAction()->label('Сохранить'),
            Action::make('back')
                ->label('К списку товаров')
                ->color('gray')
                ->url(ProductResource::getUrl('index')),
        ];
    }

    private static function mmToCm(?int $mm): ?string
    {
        return $mm ? rtrim(rtrim(number_format($mm / 10, 1, '.', ''), '0'), '.') : null;
    }

    private static function cmToMm(mixed $cm): ?int
    {
        if (blank($cm)) {
            return null;
        }
        $mm = (int) round((float) str_replace(',', '.', (string) $cm) * 10);

        return $mm > 0 ? $mm : null;
    }
}
