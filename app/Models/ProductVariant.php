<?php

namespace App\Models;

use App\Support\Money;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;
use Illuminate\Database\Eloquent\Relations\HasOne;

class ProductVariant extends Model
{
    protected $guarded = [];

    protected $casts = [
        'dimensions_verified' => 'boolean',
        'is_default' => 'boolean',
        'is_active' => 'boolean',
        'discount_value' => 'integer',
        'discount_until' => 'date',
    ];

    public const DISCOUNT_PERCENT = 'percent';

    public const DISCOUNT_AMOUNT = 'amount';

    /** Скидка в процентах — не больше этого. */
    public const MAX_DISCOUNT_PERCENT = 90;

    public function product(): BelongsTo
    {
        return $this->belongsTo(Product::class);
    }

    public function quota(): HasOne
    {
        return $this->hasOne(StockQuota::class);
    }

    /**
     * Доступно к продаже с сайта: выделенная квота минус резервы и продажи.
     * Без цены (0 — «не назначена» в «Каталог → Цены») купить нельзя.
     */
    public function available(): int
    {
        $quota = $this->quota;

        if (! $quota || (int) $this->price <= 0) {
            return 0;
        }

        return max(0, $quota->allocated - $quota->reserved - $quota->sold);
    }

    /**
     * Цена без скидки, копейки. Покупатель платит price; при скидке цена
     * до неё лежит в compare_at_price.
     */
    public function basePrice(): int
    {
        return $this->hasDiscount() ? (int) $this->compare_at_price : (int) $this->price;
    }

    public function hasDiscount(): bool
    {
        return $this->discount_kind !== null && (int) $this->compare_at_price > (int) $this->price && (int) $this->price > 0;
    }

    /** Зачёркнутая цена на витрине, если она выше цены. */
    public function oldPrice(): ?int
    {
        return (int) $this->price > 0 && (int) $this->compare_at_price > (int) $this->price ? (int) $this->compare_at_price : null;
    }

    /** «−15 %» или «−50 ₽»; без скидки — null. */
    public function discountLabel(): ?string
    {
        if (! $this->hasDiscount()) {
            return null;
        }

        return $this->discount_kind === self::DISCOUNT_PERCENT
            ? '−'.$this->discount_value.' %'
            : '−'.Money::rub((int) $this->compare_at_price - (int) $this->price);
    }

    /**
     * Цена со скидкой, копейки. Процент округляется до целого рубля,
     * сумма вычитается как есть.
     */
    public static function salePrice(int $base, ?string $kind, ?int $value): int
    {
        if ($base <= 0 || ! $kind || ! $value) {
            return max(0, $base);
        }
        if ($kind === self::DISCOUNT_PERCENT) {
            return (int) (round($base * (100 - min($value, self::MAX_DISCOUNT_PERCENT)) / 10000) * 100);
        }

        return max(0, $base - $value);
    }

    /**
     * Задать цену и скидку (без сохранения). $base — цена без скидки, копейки;
     * $value — проценты или копейки; $until — последний день скидки (Y-m-d).
     */
    public function applyPricing(int $base, ?string $kind, ?int $value, ?string $until): void
    {
        $sale = self::salePrice($base, $kind, $value);
        $discounted = $base > 0 && $kind && $value && $sale < $base && $sale > 0;

        $this->price = $discounted ? $sale : max(0, $base);
        $this->compare_at_price = $discounted ? $base : null;
        $this->discount_kind = $discounted ? $kind : null;
        $this->discount_value = $discounted ? $value : null;
        $this->discount_until = $discounted && $until ? $until : null;
    }

    /** Название варианта: «200 мл · сочная вишня». Используется в админке. */
    public function optionLabel(): string
    {
        return collect([$this->option_volume, $this->option_aroma])
            ->filter()
            ->implode(' · ');
    }

    /**
     * Подпись для витрины. Если аромат не вынесен в ось варианта, берём его
     * с товара: покупателю важен аромат, а не то, как он смоделирован.
     */
    public function storefrontLabel(): string
    {
        return collect([$this->option_volume, $this->option_aroma ?: $this->product?->aroma])
            ->filter()
            ->implode(' · ');
    }
}
