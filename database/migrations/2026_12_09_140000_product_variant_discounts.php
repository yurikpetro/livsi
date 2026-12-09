<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

/**
 * Обновление 20 — скидка у артикула: в процентах или в рублях, по желанию до даты.
 *
 * Цена, которую платит покупатель, по-прежнему в product_variants.price —
 * корзина, заказы, оплата и чеки не меняются. Цена до скидки — в
 * compare_at_price (поле уже было: «Цена до скидки», фид отдаёт его как oldprice).
 * Здесь только то, как скидку задали: процент или сумма и срок.
 *
 * Если у артикула уже стояла «цена до скидки» выше цены — это скидка в рублях.
 */
return new class extends Migration
{
    public function up(): void
    {
        Schema::table('product_variants', function (Blueprint $table): void {
            if (! Schema::hasColumn('product_variants', 'discount_kind')) {
                $table->string('discount_kind', 10)->nullable()->after('compare_at_price');   // percent | amount
                $table->unsignedInteger('discount_value')->nullable()->after('discount_kind'); // проценты или копейки
                $table->date('discount_until')->nullable()->after('discount_value');           // включительно, по Москве
            }
        });

        DB::table('product_variants')
            ->whereNull('discount_kind')
            ->whereNotNull('compare_at_price')
            ->whereColumn('compare_at_price', '>', 'price')
            ->where('price', '>', 0)
            ->update([
                'discount_kind' => 'amount',
                'discount_value' => DB::raw('compare_at_price - price'),
            ]);
    }

    public function down(): void
    {
        Schema::table('product_variants', function (Blueprint $table): void {
            $table->dropColumn(['discount_kind', 'discount_value', 'discount_until']);
        });
    }
};
