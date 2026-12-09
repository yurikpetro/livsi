<?php

namespace App\Models;

use App\Support\Plural;
use App\Support\SmartSearch;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Database\Eloquent\Collection;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;
use Illuminate\Database\Eloquent\Relations\BelongsToMany;
use Illuminate\Database\Eloquent\Relations\HasMany;
use Illuminate\Support\Str;

class Product extends Model
{
    protected $guarded = [];

    protected $attributes = [
        'auto_recommendations' => true,
    ];

    protected $casts = [
        'auto_recommendations' => 'boolean',
        'recommended_product_ids' => 'array',
        'is_pro' => 'boolean',
        'is_bundle' => 'boolean',
        'is_active' => 'boolean',
        'rating' => 'float',
        'shelf_life_years' => 'float',
        'vat_rate' => 'float',
        'published_at' => 'datetime',
    ];

    protected static function booted(): void
    {
        static::saving(function (Product $product): void {
            // Срок годности вводится числом лет; текст для сайта собираем из него.
            if ($product->isDirty('shelf_life_years') && $product->shelf_life_years !== null) {
                $product->shelf_life = self::shelfLifeText((float) $product->shelf_life_years);
            } elseif ($product->isDirty('shelf_life')) {
                $product->shelf_life = self::normalizeShelfLife($product->shelf_life);
            }
            if (! $product->exists || $product->isDirty('product_line_id')) {
                $product->is_pro = $product->line()->whereIn('code', ProductLine::PROFESSIONAL_CODES)->exists();
            }
        });

        // Поисковый текст пересобирается после сохранения, а не до: связи
        // (назначения, задачи) синхронизируются уже после самой модели.
        static::saved(fn (Product $product) => $product->rebuildSearchText());

        // Сменили адрес товара — со старого сайт сам ведёт на новый (301):
        // ссылки из выдачи, соцсетей и чатов не превращаются в «не найдено».
        static::updated(function (Product $product): void {
            if ($product->wasChanged('slug') && filled($product->getOriginal('slug'))) {
                SeoRedirect::follow('/product/'.$product->getOriginal('slug'), route('catalog.show', $product, false));
            }
        });
    }

    public function line(): BelongsTo
    {
        return $this->belongsTo(ProductLine::class, 'product_line_id');
    }

    /**
     * Дополнительные линейки набора: основная — в product_line_id, остальные здесь.
     * Набор виден во всех своих линейках.
     */
    public function extraLines(): BelongsToMany
    {
        return $this->belongsToMany(ProductLine::class, 'product_extra_lines');
    }

    /** Товары линейки: основная линейка или одна из дополнительных (у набора). */
    public function scopeInLine(Builder $query, int $lineId): Builder
    {
        return $query->where(fn (Builder $query): Builder => $query
            ->where('products.product_line_id', $lineId)
            ->orWhereHas('extraLines', fn (Builder $line): Builder => $line->whereKey($lineId)));
    }

    /** То же по коду линейки — для фильтра каталога ?line=fresh. */
    public function scopeInLineCode(Builder $query, string $code): Builder
    {
        return $query->where(fn (Builder $query): Builder => $query
            ->whereHas('line', fn (Builder $line): Builder => $line->where('code', $code))
            ->orWhereHas('extraLines', fn (Builder $line): Builder => $line->where('code', $code)));
    }

    /**
     * Порядок на сайте: «Приоритет» (меньше — выше), при равном — по названию.
     */
    public function scopeByPriority(Builder $query): Builder
    {
        return $query->orderBy('products.sort')->orderBy('products.title');
    }

    public function isProfessional(): bool
    {
        return $this->line?->isProfessional() || $this->is_pro;
    }

    /** Старый флаг сохраняет в общей подборке PRO товары, ожидающие выбора линейки. */
    public function scopeProfessional(Builder $query): Builder
    {
        return $query->where(fn (Builder $query): Builder => $query
            ->whereHas('line', fn (Builder $line): Builder => $line->whereIn('code', ProductLine::PROFESSIONAL_CODES))
            ->orWhereHas('extraLines', fn (Builder $line): Builder => $line->whereIn('code', ProductLine::PROFESSIONAL_CODES))
            ->orWhere('is_pro', true));
    }

    public function purposes(): BelongsToMany
    {
        return $this->belongsToMany(Purpose::class);
    }

    public function tasks(): BelongsToMany
    {
        return $this->belongsToMany(Task::class);
    }

    public function variants(): HasMany
    {
        return $this->hasMany(ProductVariant::class)->orderBy('sort');
    }

    public function images(): HasMany
    {
        return $this->hasMany(ProductImage::class)->orderBy('sort');
    }

    public function reviews(): HasMany
    {
        return $this->hasMany(Review::class);
    }

    public function declarations(): BelongsToMany
    {
        return $this->belongsToMany(Declaration::class)->where('is_active', true)->orderBy('sort');
    }

    public function bundleItems(): HasMany
    {
        return $this->hasMany(BundleItem::class, 'bundle_product_id');
    }

    public function defaultVariant(): ?ProductVariant
    {
        return $this->variants->firstWhere('is_default', true) ?? $this->variants->first();
    }

    /** Витрина предпочитает доступный активный вариант, затем активный без остатка. */
    public function storefrontVariant(): ?ProductVariant
    {
        $active = $this->variants->where('is_active', true);
        $available = $active->filter(fn (ProductVariant $variant): bool => $variant->available() > 0);

        return $available->firstWhere('is_default', true)
            ?? $available->first()
            ?? $active->firstWhere('is_default', true)
            ?? $active->first();
    }

    /** @return Collection<int, Product> */
    public function recommendedProducts(int $limit = 3): Collection
    {
        $query = self::active()
            ->whereKeyNot($this->getKey())
            ->with(['line', 'images', 'variants.quota']);

        if ($this->auto_recommendations) {
            return $query
                ->orderByRaw('CASE WHEN product_line_id = ? THEN 0 ELSE 1 END', [$this->product_line_id])
                ->orderBy('sort')
                ->orderBy('id')
                ->limit($limit)
                ->get();
        }

        $ids = $this->recommended_product_ids ?? [];
        $products = $query->whereKey($ids)->get()->keyBy('id');

        return new Collection(collect($ids)
            ->unique()
            ->map(fn (int|string $id): ?Product => $products->get($id))
            ->filter()
            ->take($limit)
            ->values()
            ->all());
    }

    /**
     * Минимальная цена среди активных вариантов, в копейках. Цена 0 — «не
     * назначена» (новый товар до «Каталог → Цены»), её не показываем.
     */
    public function priceFrom(): ?int
    {
        return $this->variants->where('is_active', true)->where('price', '>', 0)->min('price');
    }

    /** Есть ли хоть один вариант, доступный к продаже из квоты сайта. */
    public function isAvailable(): bool
    {
        return $this->variants->contains(fn (ProductVariant $variant): bool => $variant->is_active && $variant->available() > 0);
    }

    public function primaryImage(): ?ProductImage
    {
        return $this->images->firstWhere('is_primary', true) ?? $this->images->first();
    }

    public function scopeActive($query)
    {
        return $query->where('is_active', true);
    }

    public function getRouteKeyName(): string
    {
        return 'slug';
    }

    // ─────────────────────────────────────────── для поиска

    /** Адрес товара: латиница, цифры и дефисы. */
    public const SLUG_PATTERN = '/^[a-z0-9]+(?:-[a-z0-9]+)*$/';

    /**
     * Название с ароматом. У одной мультипенки шесть ароматов: без аромата
     * шесть страниц для Яндекса одинаковые, и он показывает одну из них.
     */
    public function displayName(): string
    {
        $title = trim((string) $this->title);
        $aroma = trim((string) $this->aroma);

        return $aroma !== '' && mb_stripos($title, $aroma) === false ? $title.' «'.$aroma.'»' : $title;
    }

    /** Заголовок страницы (title): свой из админки или собранный. */
    public function seoTitle(): string
    {
        if (filled($this->seo_title)) {
            return trim((string) $this->seo_title);
        }
        $name = $this->displayName();

        return $name.(mb_stripos($name, 'livsi') === false ? ' LIVSI' : '').' — купить в официальном магазине';
    }

    /** Описание для выдачи: своё из админки или собранное — каждое предложение с точкой. */
    public function seoDescription(): string
    {
        if (filled($this->seo_description)) {
            return trim((string) $this->seo_description);
        }
        $sentence = function (string $text): string {
            $text = trim(preg_replace('/\s+/u', ' ', $text));

            return $text === '' || preg_match('/[.!?…]$/u', $text) ? $text : $text.'.';
        };
        $parts = [$sentence((string) $this->short_description)];
        if (filled($this->aroma)) {
            $parts[] = 'Аромат «'.trim((string) $this->aroma).'».';
        }
        if ($this->line) {
            $parts[] = 'Линейка '.$this->line->title.'.';
        }
        $parts[] = 'Официальный магазин LIVSI, доставка по всей России.';

        return implode(' ', array_filter($parts));
    }

    /**
     * Свободный адрес из текста: «Очищающая мультипенка» → ochischayuschaya-multipenka
     * (русская транслитерация: ж → zh, ч → ch), занят — с -2, -3… Раньше при занятом
     * адресе дописывали буквы руками («…multipenkaаа»), и такие адреса уходили в выдачу.
     */
    public static function uniqueSlug(string $text, ?int $ignoreId = null): string
    {
        $base = Str::slug($text, '-', 'ru') ?: 'tovar';
        $slug = $base;
        for ($i = 2; static::query()->where('slug', $slug)->when($ignoreId, fn ($q) => $q->whereKeyNot($ignoreId))->exists(); $i++) {
            $slug = $base.'-'.$i;
        }

        return $slug;
    }

    // ─────────────────────────────────────────── поиск

    /**
     * Разбор строки запроса на слова в нижнем регистре.
     *
     * Нормализуем в PHP через mb_strtolower: SQLite приводит регистр только
     * для ASCII, и «ПЕНКА» не нашлась бы по «пенка».
     *
     * @return array<string>
     */
    public static function searchTerms(string $query): array
    {
        // С 18.6 — без служебных слов («для», «с»), «ё» как «е»; формы слов,
        // синонимы и раскладку добавляет SmartSearch::variants при поиске.
        return SmartSearch::terms($query);
    }

    /** «3 года», «1,5 года», «5 лет», «1 год» — для страницы товара. */
    public static function shelfLifeText(float $years): string
    {
        $years = round($years, 1);
        if (floor($years) != $years) {
            return str_replace('.', ',', (string) $years).' года';
        }

        return Plural::ru((int) $years, 'год', 'года', 'лет');
    }

    /** Лет из текста срока: «36 месяцев» → 3, «18 мес.» → 1,5, «2 года» → 2. Иначе null. */
    public static function shelfLifeYearsFromText(string $text): ?float
    {
        if (! preg_match('/^\s*(\d+(?:[.,]\d+)?)\s*(мес|год|лет)/iu', $text, $m)) {
            return null;
        }
        $number = (float) str_replace(',', '.', $m[1]);
        $years = str_starts_with(mb_strtolower($m[2]), 'мес') ? $number / 12 : $number;

        return $years > 0 && $years < 1000 ? round($years, 1) : null;
    }

    /**
     * «36 месяца» → «36 месяцев», «2 год» → «2 года»: срок годности пишут
     * руками, и форма слова при числе легко съезжает. Другой текст не трогаем.
     */
    public static function normalizeShelfLife(?string $value): ?string
    {
        if ($value === null || ! preg_match('/^\s*(\d+)\s*(мес(?:яц(?:а|ев)?)?\.?|год(?:а)?|лет)\s*$/iu', $value, $m)) {
            return $value;
        }
        $number = (int) $m[1];

        return str_starts_with(mb_strtolower($m[2]), 'мес')
            ? Plural::ru($number, 'месяц', 'месяца', 'месяцев')
            : Plural::ru($number, 'год', 'года', 'лет');
    }

    /**
     * Пересобирает `search_text`: собственные атрибуты плюс названия линейки,
     * назначений и задач. Артикулы вариантов в поле не кладём — они ищутся
     * через whereHas, а вариантов у товара может быть много.
     *
     * Связи читаются из базы заново, а не из загруженного состояния: метод
     * вызывается сразу после сохранения, когда старые связи в памяти устарели.
     */
    public function rebuildSearchText(): void
    {
        $parts = [
            $this->title,
            $this->short_description,
            $this->aroma,
            $this->effect,
            $this->composition,
            $this->active_ingredients,
            $this->line()->value('title'),
            $this->purposes()->pluck('title')->implode(' '),
            $this->tasks()->pluck('title')->implode(' '),
        ];

        $text = SmartSearch::normalize(Str::squish(implode(' ', array_filter($parts))));

        if ($text === (string) $this->search_text) {
            return;
        }

        // saveQuietly, иначе хук saved вызвал бы сам себя.
        $this->search_text = $text;
        $this->saveQuietly();
    }
}
