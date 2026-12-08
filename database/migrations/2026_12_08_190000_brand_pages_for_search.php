<?php

use App\Models\Product;
use App\Models\Setting;
use Illuminate\Database\Migrations\Migration;
use Illuminate\Support\Facades\Schema;

/**
 * Обновление 18.4, данные: страница бренда LIVSI в Л’Этуаль — в «Другие официальные
 * страницы бренда», если там пусто. Она попадает в разметку главной (sameAs) рядом с
 * WB и Ozon: так Яндекс и Google увереннее связывают livsi.shop с брендом.
 * Если поле уже заполнено в админке — не трогаем. Пустой магазин (новая установка,
 * тесты) — тоже: это настройка живого сайта LIVSI.
 */
return new class extends Migration
{
    private const LETU = 'https://www.letu.ru/brand/livsi';

    public function up(): void
    {
        if (! Schema::hasTable('settings') || ! Product::query()->exists() || trim((string) Setting::get('brand_links', '')) !== '') {
            return;
        }
        Setting::put('brand_links', self::LETU);
    }

    public function down(): void
    {
        if (trim((string) Setting::get('brand_links', '')) === self::LETU) {
            Setting::put('brand_links', '');
        }
    }
};
