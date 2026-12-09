<?php

use App\Models\Product;
use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

/**
 * Обновление 19 — новый «Каталог» в админке.
 *
 * 1. Набор может стоять в нескольких линейках: основная остаётся в
 *    products.product_line_id, остальные — в product_extra_lines.
 * 2. Срок годности вводится числом лет (1,5 года) — products.shelf_life_years.
 *    Текст на сайте (products.shelf_life) собирается из него при сохранении;
 *    для уже заполненных товаров число берём из текста: «36 месяцев» → 3.
 *
 * Ни одна колонка не удаляется, данные не теряются.
 */
return new class extends Migration
{
    public function up(): void
    {
        if (! Schema::hasTable('product_extra_lines')) {
            Schema::create('product_extra_lines', function (Blueprint $table): void {
                $table->foreignId('product_id')->constrained()->cascadeOnDelete();
                $table->foreignId('product_line_id')->constrained()->cascadeOnDelete();
                $table->primary(['product_id', 'product_line_id']);
            });
        }

        if (! Schema::hasColumn('products', 'shelf_life_years')) {
            Schema::table('products', function (Blueprint $table): void {
                $table->decimal('shelf_life_years', 4, 1)->nullable()->after('shelf_life');
            });
        }

        foreach (DB::table('products')->whereNull('shelf_life_years')->whereNotNull('shelf_life')->get(['id', 'shelf_life']) as $row) {
            $years = Product::shelfLifeYearsFromText((string) $row->shelf_life);
            if ($years !== null) {
                DB::table('products')->where('id', $row->id)->update(['shelf_life_years' => $years]);
            }
        }
    }

    public function down(): void
    {
        Schema::dropIfExists('product_extra_lines');

        if (Schema::hasColumn('products', 'shelf_life_years')) {
            Schema::table('products', function (Blueprint $table): void {
                $table->dropColumn('shelf_life_years');
            });
        }
    }
};
