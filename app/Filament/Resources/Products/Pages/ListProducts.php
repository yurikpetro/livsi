<?php

namespace App\Filament\Resources\Products\Pages;

use App\Filament\Resources\Products\ProductResource;
use App\Filament\Resources\Products\Support\PricingInput;
use App\Models\ProductLine;
use App\Models\ProductVariant;
use App\Services\SiteStockService;
use App\Support\Money;
use Filament\Actions\Action;
use Filament\Notifications\Notification;
use Filament\Resources\Pages\Page;
use Filament\Support\Enums\Width;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Log;
use Illuminate\Validation\ValidationException;
use Throwable;

/**
 * «Каталог → Товары» (обновление 20): цена, скидка и остаток — в том же
 * списке, без отдельных «Цен» и «Остатков».
 *
 * Строка — артикул (вариант товара). По умолчанию просмотр; «Массовое
 * редактирование» открывает поля цены, скидки и остатка во всех строках;
 * галочки + «Применить к выбранным» меняют сразу несколько. Пишется только
 * изменённое, одной транзакцией.
 */
class ListProducts extends Page
{
    protected static string $resource = ProductResource::class;

    protected string $view = 'filament.products.list';

    protected static ?string $title = 'Товары';

    protected static ?string $breadcrumb = 'Список';

    protected Width|string|null $maxContentWidth = Width::Full;

    public string $search = '';

    public string $line = '';

    public bool $editing = false;

    /** @var array<int|string, array<string, string>> Поля по id артикула: price, discount, kind, until, stock. */
    public array $values = [];

    /** @var array<int|string, array<string, string>> Как было, когда открыли правку. */
    public array $original = [];

    /** @var list<string> Отмеченные галочками артикулы. */
    public array $selected = [];

    public string $bulkKind = 'discount_percent';

    public string $bulkValue = '';

    public string $bulkUntil = '';

    public const BULK_KINDS = [
        'discount_percent' => 'скидку, %',
        'discount_amount' => 'скидку, ₽',
        'no_discount' => 'убрать скидку',
        'price' => 'цену, ₽',
        'price_percent' => 'цену на ± %',
        'stock' => 'остаток, шт.',
        'stock_add' => 'остаток на ± шт.',
    ];

    protected function getHeaderActions(): array
    {
        return [
            Action::make('massEdit')
                ->label(fn (): string => $this->editing ? 'Массовое редактирование: включено' : 'Массовое редактирование')
                ->color(fn (): string => $this->editing ? 'primary' : 'gray')
                ->outlined(fn (): bool => $this->editing)
                ->icon('heroicon-m-pencil-square')
                ->action(fn () => $this->editing ? $this->cancelEditing() : $this->startEditing()),
            Action::make('create')
                ->label('Новый товар')
                ->url(ProductResource::getUrl('create')),
        ];
    }

    public function startEditing(): void
    {
        $this->original = $this->variants()
            ->mapWithKeys(fn (ProductVariant $variant): array => [$variant->id => PricingInput::fromVariant($variant)])
            ->all();
        $this->values = $this->original;
        $this->resetValidation();
        $this->editing = true;
    }

    public function cancelEditing(): void
    {
        $this->values = [];
        $this->original = [];
        $this->resetValidation();
        $this->editing = false;
    }

    public function setLine(string $code): void
    {
        $this->line = $code;
    }

    public function toggleAll(): void
    {
        $visible = $this->rows()->pluck('id')->map(fn ($id): string => (string) $id)->all();
        $this->selected = array_diff($visible, $this->selected) === []
            ? array_values(array_diff($this->selected, $visible))
            : array_values(array_unique([...$this->selected, ...$visible]));
    }

    public function clearSelection(): void
    {
        $this->selected = [];
    }

    /** «Применить к выбранным»: меняет поля в форме, сохраняется кнопкой «Сохранить». */
    public function applyBulk(): void
    {
        $this->resetValidation('bulkValue');
        $kind = array_key_exists($this->bulkKind, self::BULK_KINDS) ? $this->bulkKind : 'discount_percent';
        $raw = PricingInput::clean($this->bulkValue);
        if ($kind !== 'no_discount' && ($raw === '' || ! is_numeric($raw))) {
            throw ValidationException::withMessages(['bulkValue' => 'Введите число.']);
        }
        if ($this->selected === []) {
            return;
        }
        if (! $this->editing) {
            $this->startEditing();
        }
        $number = (float) $raw;

        foreach ($this->selected as $id) {
            if (! isset($this->values[$id])) {
                continue;
            }
            $row = $this->values[$id];
            $price = (float) PricingInput::clean($row['price']);
            if ($kind === 'discount_percent' || $kind === 'discount_amount') {
                $row['kind'] = $kind === 'discount_percent' ? ProductVariant::DISCOUNT_PERCENT : ProductVariant::DISCOUNT_AMOUNT;
                $row['discount'] = $kind === 'discount_percent' ? (string) (int) round($number) : self::rubles($number);
                $row['until'] = $this->bulkUntil;
            } elseif ($kind === 'no_discount') {
                $row['discount'] = '';
                $row['until'] = '';
            } elseif ($kind === 'price') {
                $row['price'] = self::rubles($number);
            } elseif ($kind === 'price_percent' && $price > 0) {
                $row['price'] = (string) max(0, (int) round($price * (100 + $number) / 100));
            } elseif ($kind === 'stock') {
                $row['stock'] = (string) max(0, (int) round($number));
            } elseif ($kind === 'stock_add') {
                $row['stock'] = (string) max(0, (int) PricingInput::clean($row['stock']) + (int) round($number));
            }
            $this->values[$id] = $row;
        }
    }

    public function save(): void
    {
        if (! $this->editing) {
            return;
        }

        $changed = [];
        foreach ($this->values as $id => $row) {
            if ($this->rowChanges((string) $id) !== []) {
                $changed[(int) $id] = $row;
            }
        }

        $this->resetValidation();
        $errors = [];
        foreach ($changed as $id => $row) {
            foreach (PricingInput::errors($row) as $field => $message) {
                $errors["values.$id.$field"] = $message;
            }
        }
        if ($errors !== []) {
            Notification::make()->danger()->title('Не сохранено')->body('Проверьте строки, подсвеченные красным.')->send();

            throw ValidationException::withMessages($errors);
        }

        if ($changed !== []) {
            try {
                DB::transaction(function () use ($changed): void {
                    $stock = app(SiteStockService::class);
                    foreach ($changed as $id => $row) {
                        $variant = ProductVariant::query()->whereKey($id)->lockForUpdate()->first();
                        if (! $variant) {
                            continue;
                        }
                        $fields = $this->rowChanges((string) $id);
                        $input = PricingInput::normalize($row);
                        if (array_intersect($fields, ['price', 'discount', 'kind', 'until']) !== []) {
                            $variant->applyPricing($input['base'], $input['kind'], $input['value'], $input['until']);
                            $variant->save();
                        }
                        if (in_array('stock', $fields, true)) {
                            $stock->setAvailable($variant->id, $input['stock'], 'Остаток в «Товарах»');
                        }
                    }
                });
            } catch (Throwable $exception) {
                Log::error('Товары: массовая правка не сохранилась', ['error' => $exception->getMessage()]);
                Notification::make()->danger()->title('Не сохранилось')->body('Ничего не изменено. Попробуйте ещё раз; если повторится — напишите разработчику.')->send();

                return;
            }
        }

        $this->cancelEditing();
        $this->selected = [];
        Notification::make()->success()
            ->title($changed === [] ? 'Изменений нет' : 'Сохранено')
            ->body($changed === [] ? null : 'Изменено строк: '.count($changed).'. На сайте уже видно.')
            ->send();
    }

    /** @return list<string> какие поля строки отличаются от того, что было */
    public function rowChanges(string $id): array
    {
        if (! isset($this->values[$id], $this->original[$id])) {
            return [];
        }
        $now = $this->values[$id];
        $was = $this->original[$id];
        $fields = [];
        foreach (['price', 'stock'] as $field) {
            if (PricingInput::clean($now[$field] ?? '') !== PricingInput::clean($was[$field] ?? '')) {
                $fields[] = $field;
            }
        }
        $discountNow = PricingInput::clean($now['discount'] ?? '');
        $discountWas = PricingInput::clean($was['discount'] ?? '');
        if ($discountNow !== $discountWas) {
            $fields[] = 'discount';
        }
        if ($discountNow !== '' && ($now['kind'] ?? '') !== ($was['kind'] ?? '')) {
            $fields[] = 'kind';
        }
        if ($discountNow !== '' && trim((string) ($now['until'] ?? '')) !== trim((string) ($was['until'] ?? ''))) {
            $fields[] = 'until';
        }

        return $fields;
    }

    /** @return Collection<int, ProductVariant> */
    protected function variants(): Collection
    {
        return $this->query()->get();
    }

    protected function query(): Builder
    {
        return ProductVariant::query()
            ->select('product_variants.*')
            ->join('products', 'products.id', '=', 'product_variants.product_id')
            ->with(['product.images', 'product.line', 'product.extraLines', 'quota'])
            ->orderBy('products.sort')
            ->orderBy('products.title')
            ->orderBy('product_variants.sort')
            ->orderBy('product_variants.id');
    }

    /** @return Collection<int, ProductVariant> */
    protected function rows(): Collection
    {
        $search = mb_strtolower(trim($this->search));
        $line = $this->line;

        return $this->variants()->filter(function (ProductVariant $variant) use ($search, $line): bool {
            $product = $variant->product;
            if ($line !== '' && $product?->line?->code !== $line && ! $product?->extraLines->contains('code', $line)) {
                return false;
            }

            return $search === '' || str_contains(mb_strtolower($product?->title.' '.$variant->storefrontLabel().' '.$variant->sku.' '.$product?->sku), $search);
        })->values();
    }

    /** @return array<string, mixed> */
    protected function getViewData(): array
    {
        $all = $this->variants();
        $rows = $this->rows()->map(fn (ProductVariant $variant): array => $this->present($variant));
        $counts = ['sale' => 0, 'out' => 0, 'none' => 0];
        foreach ($all as $variant) {
            $counts[$variant->price <= 0 ? 'none' : ($variant->available() > 0 ? 'sale' : 'out')]++;
        }
        $visibleIds = $rows->pluck('id')->map(fn ($id): string => (string) $id)->all();
        $changedRows = $this->editing ? count(array_filter(array_keys($this->values), fn ($id): bool => $this->rowChanges((string) $id) !== [])) : 0;

        return [
            'rows' => $rows,
            'lines' => ProductLine::query()->orderBy('sort')->get(['code', 'title']),
            'summary' => $all->pluck('product_id')->unique()->count().' товаров · в продаже '.$counts['sale'].' · нет в наличии '.$counts['out'].' · без цены '.$counts['none'],
            'allSelected' => $visibleIds !== [] && array_diff($visibleIds, $this->selected) === [],
            'changedRows' => $changedRows,
            'bulkKinds' => self::BULK_KINDS,
        ];
    }

    /** @return array<string, mixed> Строка для шаблона. */
    protected function present(ProductVariant $variant): array
    {
        $product = $variant->product;
        $id = (string) $variant->id;
        $row = $this->editing && isset($this->values[$id]) ? $this->values[$id] : PricingInput::fromVariant($variant);
        $valid = PricingInput::errors($row) === [];
        $base = Money::toKopecks(PricingInput::clean($row['price'])) ?? 0;
        $final = $valid ? PricingInput::preview($row) : $base;
        $stock = (int) PricingInput::clean($row['stock']);
        $status = $base <= 0 ? ['Нет цены', 'danger'] : ($stock > 0 ? ['В продаже', 'success'] : ['Нет в наличии', 'gray']);
        $discount = PricingInput::clean($row['discount']);
        $hasDiscount = $discount !== '' && (float) $discount > 0 && $base > 0 && $final < $base;
        $until = $hasDiscount && $row['until'] !== '' ? date('d.m', strtotime($row['until'])) : null;
        $image = $product?->primaryImage();

        return [
            'id' => $variant->id,
            'editUrl' => $product ? ProductResource::getUrl('edit', ['record' => $product]) : null,
            'photo' => $image?->path,
            'title' => $product?->title,
            'sub' => $variant->storefrontLabel(),
            'sku' => $variant->sku,
            'lines' => collect([$product?->line?->title])->merge($product?->extraLines->pluck('title') ?? [])->filter()->unique()->values()->all(),
            'priceTxt' => $base > 0 ? Money::rub($base) : 'нет цены',
            'discountTxt' => $hasDiscount ? '−'.($row['kind'] === ProductVariant::DISCOUNT_PERCENT ? $discount.' %' : Money::rub(Money::toKopecks($discount))) : null,
            'untilTxt' => $until ? 'до '.$until : null,
            'finalTxt' => $base > 0 ? Money::rub($final) : '—',
            'oldTxt' => $hasDiscount ? Money::rub($base) : null,
            'stockTxt' => $stock.' шт.',
            'reserved' => (int) ($variant->quota?->reserved ?? 0),
            'status' => $status,
            'changed' => $this->editing ? $this->rowChanges($id) : [],
        ];
    }

    private static function rubles(float $value): string
    {
        return rtrim(rtrim(number_format(max(0, $value), 2, '.', ''), '0'), '.');
    }
}
