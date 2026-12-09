<?php

namespace App\Filament\Resources\Products\Schemas;

use App\Filament\Resources\Products\Support\PricingInput;
use App\Models\Product;
use App\Models\ProductLine;
use App\Models\ProductVariant;
use App\Support\Money;
use Filament\Forms\Components\DatePicker;
use Filament\Forms\Components\FileUpload;
use Filament\Forms\Components\Hidden;
use Filament\Forms\Components\Select;
use Filament\Forms\Components\Textarea;
use Filament\Forms\Components\TextInput;
use Filament\Forms\Components\Toggle;
use Filament\Forms\Components\ToggleButtons;
use Filament\Schemas\Components\Grid;
use Filament\Schemas\Components\Group;
use Filament\Schemas\Components\Html;
use Filament\Schemas\Components\Section;
use Filament\Schemas\Components\Utilities\Get;
use Filament\Schemas\Components\Utilities\Set;
use Filament\Schemas\Components\View;
use Filament\Schemas\Schema;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Support\HtmlString;

/**
 * Редактор товара (ТЗ «Каталог», обновление 19): две колонки, 30 % — фото,
 * 70 % — основная информация; внизу закреплённая панель «К списку товаров»
 * и «Сохранить».
 *
 * У товара один артикул (вариант по умолчанию): артикул, объём и габариты
 * пишутся в него, цена и остаток — в «Каталог → Цены» и «Каталог → Остатки».
 * Поля, которых нет в форме (photos, line_ids, rec_1…3, *_cm), разбирает
 * страница (Concerns\SavesProductEditor).
 */
class ProductForm
{
    /** Бейджи подборок на карточке товара. */
    public const BADGES = [
        'new' => 'Новинка',
        'best' => 'Бестселлер',
    ];

    public static function configure(Schema $schema): Schema
    {
        return $schema
            ->columns(10)
            ->components([
                View::make('filament.products.editor-styles')->columnSpanFull(),

                Section::make('Фотографии')
                    ->columnSpan(['default' => 10, 'lg' => 3])
                    ->extraAttributes(['class' => 'livsi-editor-photos'])
                    ->schema([
                        View::make('filament.products.main-photo'),

                        FileUpload::make('photos')
                            ->label('Миниатюры')
                            ->image()
                            ->multiple()
                            ->reorderable()
                            ->appendFiles()
                            ->panelLayout('grid')
                            ->imagePreviewHeight('140')
                            ->disk('public_images')
                            ->directory('img/catalog')
                            ->visibility('public')
                            ->maxSize(8192)
                            ->maxFiles(20)
                            ->openable()
                            // Не проверять файлы на диске: иначе фото, файла которого
                            // не нашлось, молча выпало бы из списка и удалилось при сохранении.
                            ->fetchFileInformation(false)
                            ->extraAttributes(['class' => 'livsi-photo-grid'])
                            ->helperText('Перетащите фото, чтобы поменять порядок: первое — главное, оно в каталоге и корзине. До 8 МБ, чистые кадры без инфографики.'),
                    ]),

                Group::make([
                    self::pricingSection(),

                    Section::make('Основная информация')
                        ->schema([
                            Grid::make(2)->schema([
                                TextInput::make('sku')
                                    ->label('Артикул')
                                    ->required()
                                    ->maxLength(255)
                                    ->regex('/^[\w.\-]+$/u')
                                    ->validationMessages(['regex' => 'Артикул — латиница, цифры, точка, дефис, без пробелов. Например: MultiFoamCherry.'])
                                    ->unique(table: ProductVariant::class, column: 'sku', ignorable: fn (?Product $record) => $record?->defaultVariant())
                                    ->helperText('По нему товар ищется в списке «Товары» и в заказах.'),

                                TextInput::make('sort')
                                    ->label('Приоритет на сайте')
                                    ->integer()
                                    ->minValue(0)
                                    ->maxValue(65535)
                                    ->default(100)
                                    ->required()
                                    ->helperText('Чем меньше число, тем выше товар в каталоге.'),
                            ]),

                            Grid::make(['default' => 1, 'md' => 4])->schema([
                                Select::make('line_ids')
                                    ->label('Линейка')
                                    ->options(fn (): array => ProductLine::query()->orderBy('sort')->pluck('title', 'id')->all())
                                    ->multiple()
                                    ->maxItems(fn (Get $get): ?int => $get('is_bundle') ? null : 1)
                                    ->maxItemsMessage('Одна линейка. Несколько — только у набора: включите «Набор».')
                                    ->placeholder('Выбрать')
                                    ->columnSpan(['default' => 1, 'md' => 3])
                                    ->helperText(fn (Get $get): string => $get('is_bundle')
                                        ? 'Набор виден во всех выбранных линейках.'
                                        : 'У товара одна линейка. Несколько — только у набора.'),

                                Toggle::make('is_bundle')
                                    ->label('Набор')
                                    ->live()
                                    ->inline(false)
                                    ->afterStateUpdated(function (Get $get, Set $set, bool $state): void {
                                        // Сняли «Набор» — оставляем первую линейку.
                                        if (! $state) {
                                            $set('line_ids', array_slice((array) $get('line_ids'), 0, 1));
                                        }
                                    }),
                            ]),

                            TextInput::make('title')
                                ->label('Название товара')
                                ->required()
                                ->maxLength(255)
                                ->live(onBlur: true)
                                // Адрес подставляем только новому товару: у опубликованного
                                // смена адреса ломает ссылки и накопленную выдачу.
                                ->afterStateUpdated(function (?string $state, Set $set, ?Product $record): void {
                                    if (! $record && filled($state)) {
                                        $set('slug', Product::uniqueSlug($state));
                                    }
                                }),

                            Textarea::make('short_description')
                                ->label('Краткое описание')
                                ->rows(2)
                                ->maxLength(500),

                            TextInput::make('aroma')
                                ->label('Аромат')
                                ->maxLength(255),

                            TextInput::make('volume_ml')
                                ->label('Объём (ml)')
                                ->integer()
                                ->minValue(1)
                                ->maxValue(100000)
                                ->suffix('ml'),

                            TextInput::make('effect')
                                ->label('Эффект')
                                ->maxLength(255),

                            Textarea::make('active_ingredients')
                                ->label('Основное описание')
                                ->rows(8),

                            Textarea::make('composition')
                                ->label('Состав')
                                ->rows(5)
                                ->helperText('Полный состав по документации производителя (INCI).'),

                            Textarea::make('application')
                                ->label('Способ применения')
                                ->rows(5),

                            TextInput::make('shelf_life_years')
                                ->label('Срок годности (лет)')
                                ->numeric()
                                ->minValue(0.1)
                                ->maxValue(99)
                                ->step(0.1)
                                ->helperText('Например, 3 или 1,5. На сайте: «3 года», «1,5 года».'),

                            Html::make(new HtmlString('<hr class="livsi-editor-divider">')),

                            Html::make(new HtmlString('<p class="livsi-editor-subheading">С этим товаром рекомендуем</p>')),

                            ...array_map(fn (int $n): Select => self::recommendationField($n), [1, 2, 3]),

                            Html::make(new HtmlString('<hr class="livsi-editor-divider">')),

                            Html::make(new HtmlString('<p class="livsi-editor-subheading">Габариты упаковки</p>')),

                            Grid::make(2)->schema([
                                TextInput::make('length_cm')->label('Длина (см)')->numeric()->minValue(0.1)->step(0.1),
                                TextInput::make('width_cm')->label('Ширина (см)')->numeric()->minValue(0.1)->step(0.1),
                                TextInput::make('height_cm')->label('Высота (см)')->numeric()->minValue(0.1)->step(0.1),
                                TextInput::make('weight_g')->label('Вес (грамм)')->integer()->minValue(1),
                            ]),

                            // Не из ТЗ, но без этого нельзя править адрес, бейдж и SEO:
                            // свёрнуто внизу, чтобы не мешать.
                            Section::make('Дополнительно: адрес страницы, бейдж, SEO, НДС')
                                ->collapsed()
                                ->compact()
                                ->schema([
                                    TextInput::make('slug')
                                        ->label('Адрес страницы')
                                        ->required()
                                        ->maxLength(255)
                                        ->unique(ignoreRecord: true)
                                        ->regex(Product::SLUG_PATTERN)
                                        ->validationMessages(['regex' => 'Только латинские буквы, цифры и дефис, без пробелов. Например: multipenka-greipfrut-zhasmin.'])
                                        ->helperText('Часть адреса: /product/multipenka-greipfrut-zhasmin. Если поменять, со старого адреса сайт сам будет вести на новый.'),

                                    Select::make('badge')
                                        ->label('Бейдж')
                                        ->options(self::BADGES)
                                        ->placeholder('без бейджа'),

                                    TextInput::make('vat_rate')
                                        ->label('Ставка НДС, %')
                                        ->numeric()
                                        ->minValue(0)
                                        ->maxValue(100)
                                        ->step(0.01)
                                        ->helperText('Пусто — ставка по умолчанию из настроек.'),

                                    TextInput::make('seo_title')
                                        ->label('SEO: заголовок')
                                        ->maxLength(255)
                                        ->helperText('Пусто — название товара.'),

                                    TextInput::make('seo_description')
                                        ->label('SEO: описание')
                                        ->maxLength(255)
                                        ->helperText('Пусто — краткое описание.'),
                                ]),
                        ]),
                ])->columnSpan(['default' => 10, 'lg' => 7]),
            ]);
    }

    /**
     * «Цена и наличие» (обновление 20): те же цифры, что в списке «Товары».
     * Скидка — в процентах или в рублях, по желанию до даты; цена на сайте
     * считается сразу. Сохраняет страница (Concerns\SavesProductEditor).
     */
    private static function pricingSection(): Section
    {
        return Section::make('Цена и наличие')
            ->extraAttributes(['class' => 'livsi-pricing'])
            ->schema([
                Grid::make(['default' => 2, 'md' => 3, 'xl' => 5])->schema([
                    TextInput::make('price_rub')
                        ->label('Цена, ₽')
                        ->inputMode('decimal')
                        ->placeholder('нет цены')
                        ->live(onBlur: true),

                    TextInput::make('discount_value')
                        ->label('Скидка')
                        ->inputMode('decimal')
                        ->placeholder('0')
                        ->live(onBlur: true),

                    ToggleButtons::make('discount_kind')
                        ->label('Скидка в')
                        ->options([ProductVariant::DISCOUNT_PERCENT => '%', ProductVariant::DISCOUNT_AMOUNT => '₽'])
                        ->default(ProductVariant::DISCOUNT_PERCENT)
                        ->grouped()
                        ->live(),

                    DatePicker::make('discount_until')
                        ->label('Скидка до')
                        ->helperText('Пусто — без срока')
                        ->native(false)
                        ->displayFormat('d.m.Y')
                        ->closeOnDateSelection()
                        ->live(),

                    TextInput::make('stock')
                        ->label('Остаток, шт.')
                        ->inputMode('numeric')
                        ->default('0')
                        ->live(onBlur: true),
                ]),

                Hidden::make('pricing_loaded'),

                Html::make(fn (Get $get): HtmlString => self::pricingSummary($get)),
            ]);
    }

    private static function pricingSummary(Get $get): HtmlString
    {
        $row = [
            'price' => (string) $get('price_rub'),
            'discount' => (string) $get('discount_value'),
            'kind' => (string) ($get('discount_kind') ?: ProductVariant::DISCOUNT_PERCENT),
            'until' => (string) $get('discount_until'),
            'stock' => (string) ($get('stock') ?? '0'),
        ];
        $errors = PricingInput::errors($row);
        $base = Money::toKopecks(PricingInput::clean($row['price'])) ?? 0;
        $final = $errors === [] ? PricingInput::preview($row) : $base;
        $stock = (int) PricingInput::clean($row['stock']);

        $price = $base > 0 ? '<strong style="font-size:1.25rem">'.e(Money::rub($final)).'</strong>' : '<strong>нет цены</strong>';
        if ($base > 0 && $final < $base) {
            $price .= ' <s style="opacity:.6">'.e(Money::rub($base)).'</s>';
        }
        $buy = $base <= 0 ? 'Купить нельзя: нет цены' : ($stock > 0 ? 'Можно купить: '.$stock.' шт.' : 'Купить нельзя: остаток 0 — «Нет в наличии»');
        $problems = $errors === [] ? '' : '<div style="color:var(--danger-600);margin-top:.35rem">'.e(implode(' ', $errors)).'</div>';

        return new HtmlString('<div class="livsi-pricing-summary">Цена на сайте: '.$price.' &nbsp;·&nbsp; '.e($buy).$problems.'</div>');
    }

    /** Поле «Поиск по артикулу N»: до трёх рекомендаций, без текущего товара и повторов. */
    private static function recommendationField(int $n): Select
    {
        $others = fn (Get $get): array => array_values(array_filter(array_map(
            fn (int $i) => $get('rec_'.$i),
            array_diff([1, 2, 3], [$n]),
        )));

        return Select::make('rec_'.$n)
            ->hiddenLabel()
            ->placeholder('Поиск по артикулу '.$n)
            ->searchable()
            ->allowHtml()
            ->live()
            ->searchPrompt('Введите артикул или название')
            ->noSearchResultsMessage('Не нашли такой товар')
            ->getSearchResultsUsing(fn (string $search, Get $get, ?Product $record): array => self::recommendationOptions($record, $others($get), $search))
            ->getOptionLabelUsing(fn ($value): ?string => ($product = Product::with(['images', 'variants'])->find($value))
                ? view('filament.forms.product-recommendation-option', ['product' => $product, 'sku' => self::article($product)])->render()
                : null)
            ->rule(fn (Get $get, ?Product $record) => function (string $attribute, $value, \Closure $fail) use ($get, $record, $others): void {
                if (blank($value)) {
                    return;
                }
                if ($record && (int) $value === (int) $record->getKey()) {
                    $fail('Нельзя рекомендовать сам товар.');
                } elseif (in_array((int) $value, array_map('intval', $others($get)), true)) {
                    $fail('Этот товар уже выбран в другом поле.');
                }
            });
    }

    /**
     * @param  list<int|string>  $exclude
     * @return array<int, string>
     */
    private static function recommendationOptions(?Product $record, array $exclude, string $search): array
    {
        $search = mb_strtolower(trim($search));

        return Product::query()
            ->with(['images', 'variants'])
            ->when($record, fn (Builder $query): Builder => $query->whereKeyNot($record->getKey()))
            ->whereKeyNot($exclude)
            ->orderBy('sort')
            ->orderBy('title')
            ->get()
            ->filter(fn (Product $product): bool => $search === ''
                || str_contains(mb_strtolower($product->title.' '.$product->sku.' '.self::article($product)), $search))
            ->take(30)
            ->mapWithKeys(fn (Product $product): array => [
                $product->id => view('filament.forms.product-recommendation-option', ['product' => $product, 'sku' => self::article($product)])->render(),
            ])
            ->all();
    }

    /** Артикул товара — артикул варианта по умолчанию (по нему цены, остатки, заказы). */
    public static function article(Product $product): ?string
    {
        return $product->defaultVariant()?->sku ?: $product->sku;
    }
}
