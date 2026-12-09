<?php

namespace App\Console\Commands;

use App\Models\ProductVariant;
use Illuminate\Console\Attributes\Description;
use Illuminate\Console\Attributes\Signature;
use Illuminate\Console\Command;
use Illuminate\Support\Facades\DB;

/**
 * Снимает скидки, у которых прошёл последний день (по Москве): цена
 * возвращается к цене до скидки. Запускается раз в час по расписанию.
 */
#[Signature('catalog:end-discounts')]
#[Description('Снять скидки, срок которых закончился')]
class CatalogEndDiscounts extends Command
{
    public function handle(): int
    {
        $today = now('Europe/Moscow')->toDateString();
        $ended = 0;

        $ids = ProductVariant::query()
            ->whereNotNull('discount_kind')
            ->whereNotNull('discount_until')
            ->whereDate('discount_until', '<', $today)
            ->pluck('id');

        foreach ($ids as $id) {
            DB::transaction(function () use ($id, $today, &$ended): void {
                $variant = ProductVariant::query()->whereKey($id)->lockForUpdate()->first();
                if (! $variant || ! $variant->discount_kind || ! $variant->discount_until || $variant->discount_until->toDateString() >= $today) {
                    return;
                }
                $variant->applyPricing($variant->basePrice(), null, null, null);
                $variant->save();
                $ended++;
            });
        }

        $this->info('Снято скидок: '.$ended);

        return self::SUCCESS;
    }
}
