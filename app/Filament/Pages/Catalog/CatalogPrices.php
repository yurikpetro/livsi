<?php

namespace App\Filament\Pages\Catalog;

use App\Models\ProductVariant;
use App\Support\Money;
use BackedEnum;
use Filament\Support\Icons\Heroicon;

/**
 * «Каталог → Цены»: цена каждого артикула в рублях.
 *
 * Без цены (или с ценой 0) товар виден на сайте, но купить его нельзя.
 * Скидок и старых цен здесь нет — только текущая цена.
 */
class CatalogPrices extends CatalogGridPage
{
    protected static string|BackedEnum|null $navigationIcon = Heroicon::OutlinedTag;

    protected static ?int $navigationSort = 11;

    protected static ?string $navigationLabel = 'Цены';

    protected static ?string $title = 'Цены';

    protected static ?string $slug = 'catalog/prices';

    public function hint(): string
    {
        return 'Без цены товар виден на сайте, но купить его нельзя. Цена в рублях, без скидок.';
    }

    public function valueLabel(): string
    {
        return 'Цена, ₽';
    }

    protected function inputValue(ProductVariant $variant): ?string
    {
        return $variant->price > 0 ? Money::toRubles($variant->price) : null;
    }

    public function displayValue(ProductVariant $variant): string
    {
        return $variant->price > 0 ? Money::rub($variant->price) : '';
    }

    public function inputHint(): array
    {
        return ['step' => '0.01', 'min' => '0', 'inputmode' => 'decimal', 'placeholder' => 'нет цены'];
    }

    protected function valueRules(): array
    {
        return ['nullable', 'numeric', 'min:0', 'max:10000000', 'decimal:0,2'];
    }

    protected function persist(array $changed): void
    {
        $variants = ProductVariant::query()->whereKey(array_keys($changed))->lockForUpdate()->get()->keyBy('id');

        foreach ($changed as $id => $rubles) {
            $variant = $variants->get($id);
            if ($variant === null) {
                continue;
            }
            // Пустое поле — цены нет: товар на сайте, но «в корзину» не появится.
            $variant->price = Money::toKopecks($rubles) ?? 0;
            $variant->save();
        }
    }
}
