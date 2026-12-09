<?php

namespace App\Filament\Pages\Catalog;

use App\Filament\Resources\Products\ProductResource;
use App\Models\ProductVariant;
use Filament\Notifications\Notification;
use Filament\Pages\Page;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Log;
use Illuminate\Validation\ValidationException;
use Throwable;

/**
 * Общее для «Каталог → Цены» и «Каталог → Остатки» (ТЗ «Каталог»).
 *
 * Список артикулов из той же базы, что и «Товары»: строка — вариант товара.
 * По умолчанию только просмотр; «Редактировать» открывает поля у всех строк
 * сразу, «Сохранить» пишет только изменённые, «Отмена» всё возвращает.
 */
abstract class CatalogGridPage extends Page
{
    protected static string|\UnitEnum|null $navigationGroup = 'Каталог';

    protected string $view = 'filament.catalog.grid';

    public string $search = '';

    public bool $editing = false;

    /** @var array<int|string, string|null> Значения полей по id варианта. */
    public array $values = [];

    /** @var array<int|string, string|null> Что было в базе, когда нажали «Редактировать». */
    public array $original = [];

    /** Заголовок второй колонки: «Цена, ₽», «Остаток, шт.». */
    abstract public function valueLabel(): string;

    /** Значение для поля ввода. */
    abstract protected function inputValue(ProductVariant $variant): ?string;

    /** Значение в режиме просмотра. */
    abstract public function displayValue(ProductVariant $variant): string;

    /** @return array<int, mixed> Правила проверки одного значения. */
    abstract protected function valueRules(): array;

    /** Записать изменённые значения (id варианта → значение); вызывается внутри транзакции. */
    abstract protected function persist(array $changed): void;

    /** Строка пояснения над списком. */
    public function hint(): string
    {
        return '';
    }

    /** Атрибуты поля ввода. */
    public function inputHint(): array
    {
        return ['step' => '1', 'min' => '0', 'inputmode' => 'numeric'];
    }

    public static function canAccess(): bool
    {
        return (bool) auth()->user()?->is_admin;
    }

    public function startEditing(): void
    {
        $this->original = $this->allVariants()
            ->mapWithKeys(fn (ProductVariant $variant): array => [$variant->id => $this->inputValue($variant)])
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
        // Браузер больше не спрашивает «уйти со страницы?».
        $this->dispatch('catalog-grid-clean');
    }

    public function save(): void
    {
        if (! $this->editing) {
            return;
        }

        $changed = [];
        foreach ($this->values as $id => $value) {
            $value = is_string($value) ? trim(str_replace(["\u{00A0}", ' '], '', $value)) : $value;
            $value = is_string($value) ? str_replace(',', '.', $value) : $value;
            if ((string) $value !== (string) ($this->original[$id] ?? '')) {
                $changed[(int) $id] = $value;
            }
        }

        $this->resetValidation();
        $errors = [];
        foreach ($changed as $id => $value) {
            $validator = validator(['value' => $value], ['value' => $this->valueRules()], [], ['value' => mb_strtolower($this->valueLabel())]);
            if ($validator->fails()) {
                $errors["values.$id"] = $validator->errors()->first('value');
            }
        }
        if ($errors !== []) {
            throw ValidationException::withMessages($errors);
        }

        if ($changed !== []) {
            try {
                DB::transaction(fn () => $this->persist($changed));
            } catch (ValidationException $exception) {
                throw $exception;
            } catch (Throwable $exception) {
                Log::error('Каталог: не сохранилось', ['page' => static::class, 'error' => $exception->getMessage()]);
                Notification::make()->danger()->title('Не сохранилось')->body('Ничего не изменено. Попробуйте ещё раз; если повторится — напишите разработчику.')->send();

                return;
            }
        }

        $this->cancelEditing();
        Notification::make()->success()
            ->title($changed === [] ? 'Изменений нет' : 'Сохранено')
            ->body($changed === [] ? null : 'Изменено строк: '.count($changed).'. На сайте уже видно.')
            ->send();
    }

    /** @return Collection<int, ProductVariant> */
    protected function allVariants(): Collection
    {
        return $this->query()->get();
    }

    protected function query(): Builder
    {
        return ProductVariant::query()
            ->select('product_variants.*')
            ->join('products', 'products.id', '=', 'product_variants.product_id')
            ->with(['product.images', 'quota'])
            ->orderBy('products.sort')
            ->orderBy('products.title')
            ->orderBy('product_variants.sort')
            ->orderBy('product_variants.id');
    }

    /** @return array<string, mixed> */
    protected function getViewData(): array
    {
        $search = trim($this->search);
        $rows = $this->query()
            ->when($search !== '', function (Builder $query) use ($search): void {
                $like = '%'.str_replace(['\\', '%', '_'], ['\\\\', '\\%', '\\_'], mb_strtolower($search)).'%';
                $query->where(fn (Builder $inner) => $inner
                    ->whereRaw('lower(product_variants.sku) like ?', [$like])
                    ->orWhereRaw('lower(products.title) like ?', [$like]));
            })
            ->get();

        return [
            'rows' => $rows,
            'editUrl' => fn (ProductVariant $variant): string => ProductResource::getUrl('edit', ['record' => $variant->product_id]),
        ];
    }
}
