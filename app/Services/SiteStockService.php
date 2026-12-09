<?php

namespace App\Services;

use App\Models\StockQuota;

/**
 * Остаток сайта из админки: «можно продать столько-то штук».
 *
 * Остаток = выделено − в резерве − продано. Задают остаток, а пересчитывается
 * только «выделено»: резервы неоплаченных заказов и продажи не трогаются.
 * Каждая правка — движение квоты «adjust». Вызывать внутри транзакции.
 */
class SiteStockService
{
    /** @return int|null разница в «выделено» или null, если менять нечего */
    public function setAvailable(int $variantId, int $wanted, string $comment): ?int
    {
        StockQuota::firstOrCreate(['product_variant_id' => $variantId], ['allocated' => 0, 'reserved' => 0, 'sold' => 0]);
        $quota = StockQuota::query()->where('product_variant_id', $variantId)->lockForUpdate()->firstOrFail();

        $wanted = max(0, $wanted);
        if ($wanted === $quota->available()) {
            return null;
        }

        $allocated = $wanted + $quota->reserved + $quota->sold;
        $difference = $allocated - $quota->allocated;
        $quota->allocated = $allocated;
        $quota->allocated_at = now();
        $quota->save();

        $quota->movements()->create([
            'type' => 'adjust',
            'qty' => $difference,
            'comment' => $comment,
            'user_id' => auth()->id(),
        ]);

        return $difference;
    }
}
