<?php

namespace App\Filament\Resources\Products\Pages;

use App\Filament\Resources\Products\Pages\Concerns\SavesProductEditor;
use App\Filament\Resources\Products\ProductResource;
use App\Models\Product;
use Filament\Actions\DeleteAction;
use Filament\Resources\Pages\EditRecord;
use Filament\Support\Enums\Alignment;
use Filament\Support\Enums\Width;
use Illuminate\Database\Eloquent\Model;

/** Редактор товара: отдельная страница, фото слева, данные справа, панель внизу. */
class EditProduct extends EditRecord
{
    use SavesProductEditor;

    protected static string $resource = ProductResource::class;

    public static string|Alignment $formActionsAlignment = Alignment::End;

    public static bool $formActionsAreSticky = true;

    protected ?bool $hasDatabaseTransactions = true;

    // Уйти со страницы с несохранёнными правками — браузер спросит.
    protected ?bool $hasUnsavedDataChangesAlert = true;

    protected Width|string|null $maxContentWidth = Width::Full;

    public function getTitle(): string
    {
        return 'Товар: '.$this->getRecord()->title;
    }

    protected function getHeaderActions(): array
    {
        return [
            DeleteAction::make(),
        ];
    }

    protected function mutateFormDataBeforeFill(array $data): array
    {
        return $this->editorFill($this->getRecord(), $data);
    }

    /** @param Product $record */
    /** Цена, скидка и остаток проверяются до записи — ошибка у своего поля. */
    protected function mutateFormDataBeforeSave(array $data): array
    {
        $this->validatePricing($data);

        return $data;
    }

    protected function handleRecordUpdate(Model $record, array $data): Model
    {
        $record->update($this->productAttributes($data, $record));
        $this->saveEditorExtras($record, $data);

        return $record;
    }

    protected function afterSave(): void
    {
        // Фото и артикул поменялись в базе — показываем то, что теперь сохранено.
        $this->getRecord()->refresh();
        $this->fillForm();
    }

    protected function getSavedNotificationTitle(): ?string
    {
        return 'Сохранено и опубликовано на сайте';
    }

    protected function getRedirectUrl(): ?string
    {
        return null;
    }
}
