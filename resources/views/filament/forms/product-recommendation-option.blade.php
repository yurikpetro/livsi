<span class="product-recommendation-option" style="display: flex; align-items: center; justify-content: space-between; gap: 12px; width: 100%; min-width: 0;">
    <span style="min-width: 0; white-space: normal;">
        {{ $product->title }}
        @php($article = $sku ?? $product->sku)
        @if (filled($article))
            <small style="display: block; opacity: .65;">{{ $article }}</small>
        @endif
    </span>
    @if ($image = $product->images->sortBy('sort')->first())
        <img src="{{ asset($image->path) }}" alt="" width="40" height="40" loading="lazy"
             style="width: 40px; height: 40px; flex-shrink: 0; object-fit: cover; border-radius: 4px;">
    @else
        <span aria-hidden="true" style="display: flex; align-items: center; justify-content: center; width: 40px; height: 40px; flex-shrink: 0; opacity: .4;">—</span>
    @endif
</span>
