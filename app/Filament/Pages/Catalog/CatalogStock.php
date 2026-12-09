<?php

namespace App\Filament\Pages\Catalog;

use App\Models\ProductVariant;
use App\Models\StockQuota;
use BackedEnum;
use Filament\Support\Icons\Heroicon;

/**
 * «Каталог → Остатки»: сколько штук можно продать на сайте.
 *
 * Это та же квота сайта, что в «Склад → Квота сайта»: остаток = выделено −
 * в резерве − продано. Вводят остаток, а выделенное пересчитывается так,
 * чтобы резервы неоплаченных заказов и продажи не потерялись. Каждая правка
 * пишется в движения квоты.
 */
class CatalogStock extends CatalogGridPage
{
    protected static string|BackedEnum|null $navigationIcon = Heroicon::OutlinedCube;

    protected static ?int $navigationSort = 12;

    protected static ?string $navigationLabel = 'Остатки';

    protected static ?string $title = 'Остатки';

    protected static ?string $slug = 'catalog/stock';

    public function hint(): string
    {
        return 'Сколько штук можно продать на сайте. При 0 товар показывается «Нет в наличии». Резервы неоплаченных заказов учитываются сами.';
    }

    public function valueLabel(): string
    {
        return 'Остаток, шт.';
    }

    protected function inputValue(ProductVariant $variant): ?string
    {
        return (string) ($variant->quota?->available() ?? 0);
    }

    public function displayValue(ProductVariant $variant): string
    {
        return (string) ($variant->quota?->available() ?? 0);
    }

    protected function valueRules(): array
    {
        return ['required', 'integer', 'min:0', 'max:1000000'];
    }

    protected function persist(array $changed): void
    {
        foreach ($changed as $variantId => $value) {
            if (! ProductVariant::query()->whereKey($variantId)->exists()) {
                continue;
            }
            StockQuota::firstOrCreate(['product_variant_id' => $variantId], ['allocated' => 0, 'reserved' => 0, 'sold' => 0]);
            $quota = StockQuota::query()->where('product_variant_id', $variantId)->lockForUpdate()->firstOrFail();

            $wanted = (int) $value;
            if ($wanted === $quota->available()) {
                continue;
            }
            // Резерв и продажи не трогаем: меняется только выделенное.
            $allocated = $wanted + $quota->reserved + $quota->sold;
            $difference = $allocated - $quota->allocated;
            $quota->allocated = $allocated;
            $quota->allocated_at = now();
            $quota->save();

            $quota->movements()->create([
                'type' => 'adjust',
                'qty' => $difference,
                'comment' => 'Остатки в каталоге',
                'user_id' => auth()->id(),
            ]);
        }
    }
}
