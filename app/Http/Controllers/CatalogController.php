<?php

namespace App\Http\Controllers;

use App\Models\Product;
use App\Services\CatalogQuery;
use Illuminate\Http\Request;

class CatalogController extends Controller
{
    public function index(Request $request)
    {
        $query = CatalogQuery::fromRequest($request);
        if ($query->line && $query->tab !== '') {
            return redirect($query->urlForCategory(['line' => $query->line]));
        }

        if ($query->tab === 'pro') {
            $purposes = $query->purposes;
            sort($purposes);
            $line = match ($purposes) {
                ['body', 'face'] => 'pro-skin',
                ['manicure', 'pedicure'] => 'pro-manicure-pedicure',
                default => null,
            };

            if ($line !== null) {
                return redirect($query->urlForCategory(['line' => $line]), 301);
            }
        }

        $facets = $query->facets();

        // Каталог с фильтром — для поиска дубль: «?line=fresh» повторяет страницу
        // линейки, «?tab=new», назначения и задачи — тот же каталог в другом
        // составе. В декабре Яндекс держал в поиске 11 таких копий с одинаковым
        // заголовком. Линейку склеиваем со страницей линейки, остальное не индексируем.
        $filtered = $query->tab !== '' || $query->purposes !== [] || $query->tasks !== [];
        $onlyLine = $query->line !== null && ! $filtered && $query->q === '';

        return view('catalog.index', [
            'query' => $query,
            'facets' => $facets,
            'products' => $query->builder()->paginate(CatalogQuery::PER_PAGE)->withQueryString(),

            // Сортировка не меняет состав выдачи, только порядок, поэтому
            // канонический адрес — без неё. Страница в каноническом остаётся:
            // иначе вторая страница склеилась бы с первой.
            'canonical' => $onlyLine && ! $request->integer('page')
                ? route('catalog.line', $query->line)
                : $query->canonicalUrl($request->integer('page') ?: null),

            // Выдачу поиска и фильтры не индексируем: бесконечные варианты
            // создают мусорные страницы. По ссылкам робот всё равно ходит.
            'robots' => $query->q !== '' || $filtered ? 'noindex, follow' : null,
        ]);
    }

    /**
     * Карточка товара — отдельная страница с собственным адресом.
     * В прототипе товар открывался модалкой поверх /catalog: нечего было
     * индексировать и нельзя было дать ссылку (docs/07-design-review.md §4.1).
     */
    public function show(Product $product)
    {
        abort_unless($product->is_active, 404);

        $product->load(['line', 'images', 'variants.quota', 'purposes', 'tasks', 'reviews', 'declarations']);

        $related = $product->recommendedProducts();

        return view('catalog.show', compact('product', 'related'));
    }
}
