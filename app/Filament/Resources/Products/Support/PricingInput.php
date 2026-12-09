<?php

namespace App\Filament\Resources\Products\Support;

use App\Models\ProductVariant;
use App\Support\Money;

/**
 * Цена, скидка и остаток, как их вводят в админке (рубли, проценты, штуки), —
 * в то, что лежит в базе (копейки), и обратно. Одни правила для списка
 * «Товары» и для карточки товара.
 */
final class PricingInput
{
    public const MAX_PRICE_RUB = 10_000_000;

    public const MAX_STOCK = 1_000_000;

    /**
     * Поля для формы из артикула.
     *
     * @return array{price: string, discount: string, kind: string, until: string, stock: string}
     */
    public static function fromVariant(?ProductVariant $variant): array
    {
        if (! $variant) {
            return ['price' => '', 'discount' => '', 'kind' => ProductVariant::DISCOUNT_PERCENT, 'until' => '', 'stock' => '0'];
        }
        $base = $variant->basePrice();
        $discount = $variant->hasDiscount();

        return [
            'price' => $base > 0 ? (string) Money::toRubles($base) : '',
            'discount' => ! $discount ? '' : ($variant->discount_kind === ProductVariant::DISCOUNT_PERCENT
                ? (string) $variant->discount_value
                : (string) Money::toRubles((int) $variant->compare_at_price - (int) $variant->price)),
            'kind' => $discount ? (string) $variant->discount_kind : ProductVariant::DISCOUNT_PERCENT,
            'until' => $discount && $variant->discount_until ? $variant->discount_until->toDateString() : '',
            'stock' => (string) ($variant->quota?->available() ?? 0),
        ];
    }

    /**
     * Проверка введённого. Ключи ошибок — поля (price, discount, until, stock).
     *
     * @param  array<string, mixed>  $row
     * @return array<string, string>
     */
    public static function errors(array $row): array
    {
        $errors = [];
        $price = self::clean($row['price'] ?? '');
        $discount = self::clean($row['discount'] ?? '');
        $kind = (string) ($row['kind'] ?? ProductVariant::DISCOUNT_PERCENT);
        $stock = self::clean($row['stock'] ?? '');
        $until = trim((string) ($row['until'] ?? ''));

        if ($price !== '' && (! is_numeric($price) || (float) $price < 0 || (float) $price > self::MAX_PRICE_RUB || ! preg_match('/^\d+(\.\d{1,2})?$/', $price))) {
            $errors['price'] = 'Цена — число в рублях, не меньше 0, до копеек.';
        }

        if ($discount !== '' && (float) $discount != 0.0) {
            if ($kind === ProductVariant::DISCOUNT_PERCENT) {
                if (! ctype_digit($discount) || (int) $discount < 1 || (int) $discount > ProductVariant::MAX_DISCOUNT_PERCENT) {
                    $errors['discount'] = 'Скидка в процентах — целое число от 1 до '.ProductVariant::MAX_DISCOUNT_PERCENT.'.';
                }
            } elseif ($kind === ProductVariant::DISCOUNT_AMOUNT) {
                if (! preg_match('/^\d+(\.\d{1,2})?$/', $discount) || (float) $discount <= 0) {
                    $errors['discount'] = 'Скидка в рублях — число больше 0, до копеек.';
                } elseif (! isset($errors['price']) && (Money::toKopecks($discount) ?? 0) >= (Money::toKopecks($price) ?? 0)) {
                    $errors['discount'] = 'Скидка в рублях должна быть меньше цены.';
                }
            } else {
                $errors['discount'] = 'Выберите, в чём скидка: % или ₽.';
            }
            if ($price === '' || (float) $price == 0.0) {
                $errors['discount'] ??= 'Сначала укажите цену.';
            }
            if ($until !== '' && (! preg_match('/^\d{4}-\d{2}-\d{2}$/', $until) || $until < now('Europe/Moscow')->toDateString())) {
                $errors['until'] = 'Последний день скидки — сегодня или позже.';
            }
        }

        if ($stock === '' || ! ctype_digit($stock) || (int) $stock > self::MAX_STOCK) {
            $errors['stock'] = 'Остаток — целое число штук, не меньше 0.';
        }

        return $errors;
    }

    /**
     * Проверенное — в копейки и проценты.
     *
     * @param  array<string, mixed>  $row
     * @return array{base: int, kind: ?string, value: ?int, until: ?string, stock: int}
     */
    public static function normalize(array $row): array
    {
        $base = Money::toKopecks(self::clean($row['price'] ?? '')) ?? 0;
        $discount = self::clean($row['discount'] ?? '');
        $kind = (string) ($row['kind'] ?? ProductVariant::DISCOUNT_PERCENT);
        $value = null;
        if ($discount !== '' && (float) $discount > 0 && $base > 0) {
            $value = $kind === ProductVariant::DISCOUNT_PERCENT ? (int) $discount : Money::toKopecks($discount);
        }
        $until = trim((string) ($row['until'] ?? ''));

        return [
            'base' => $base,
            'kind' => $value ? $kind : null,
            'value' => $value,
            'until' => $value && $until !== '' ? $until : null,
            'stock' => (int) self::clean($row['stock'] ?? '0'),
        ];
    }

    /** Цена на сайте по введённому (для подсказки до сохранения), копейки. */
    public static function preview(array $row): int
    {
        $n = self::normalize($row);

        return ProductVariant::salePrice($n['base'], $n['kind'], $n['value']);
    }

    public static function clean(mixed $value): string
    {
        return str_replace([' ', "\u{00A0}", ','], ['', '', '.'], trim((string) $value));
    }
}
