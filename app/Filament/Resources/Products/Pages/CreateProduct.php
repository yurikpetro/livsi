<?php

namespace App\Filament\Resources\Products\Pages;

use App\Filament\Resources\Products\Pages\Concerns\SavesProductEditor;
use App\Filament\Resources\Products\ProductResource;
use App\Models\Product;
use Filament\Resources\Pages\CreateRecord;
use Filament\Support\Enums\Alignment;
use Filament\Support\Enums\Width;
use Illuminate\Database\Eloquent\Model;

/** Новый товар: тот же редактор; после «Сохранить» он сразу на сайте, в «Ценах» и «Остатках». */
class CreateProduct extends CreateRecord
{
    use SavesProductEditor;

    protected static string $resource = ProductResource::class;

    protected static bool $canCreateAnother = false;

    public static string|Alignment $formActionsAlignment = Alignment::End;

    public static bool $formActionsAreSticky = true;

    protected ?bool $hasDatabaseTransactions = true;

    protected ?bool $hasUnsavedDataChangesAlert = true;

    protected Width|string|null $maxContentWidth = Width::Full;

    public function getTitle(): string
    {
        return 'Новый товар';
    }

    /** Цена, скидка и остаток проверяются до записи — ошибка у своего поля. */
    protected function mutateFormDataBeforeCreate(array $data): array
    {
        $this->validatePricing($data);

        return $data;
    }

    protected function handleRecordCreation(array $data): Model
    {
        $product = Product::create($this->productAttributes($data, null));
        $this->saveEditorExtras($product, $data);

        return $product;
    }

    protected function getCreatedNotificationTitle(): ?string
    {
        return 'Товар сохранён и опубликован. Цену и остаток задайте в «Ценах» и «Остатках»';
    }

    protected function getRedirectUrl(): string
    {
        return ProductResource::getUrl('edit', ['record' => $this->getRecord()]);
    }
}
