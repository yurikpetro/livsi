<?php

namespace App\Filament\Resources\Products\Tables;

use App\Filament\Resources\Products\ProductResource;
use App\Models\Product;
use Filament\Actions\EditAction;
use Filament\Tables\Columns\ImageColumn;
use Filament\Tables\Columns\TextColumn;
use Filament\Tables\Filters\SelectFilter;
use Filament\Tables\Table;
use Illuminate\Database\Eloquent\Builder;

/**
 * «Каталог → Товары»: пять столбцов — фото, название, артикул, линейка, «Изменить».
 * Цена, остаток, бейдж и прочее не удалены из базы — они в редакторе товара,
 * в «Ценах» и «Остатках».
 */
class ProductsTable
{
    public static function configure(Table $table): Table
    {
        return $table
            ->modifyQueryUsing(fn (Builder $query): Builder => $query->with(['images', 'variants', 'line', 'extraLines']))
            ->defaultSort(fn (Builder $query): Builder => $query->orderBy('sort')->orderBy('title'))
            ->recordUrl(fn (Product $record): string => ProductResource::getUrl('edit', ['record' => $record]))
            ->columns([
                ImageColumn::make('primary_image')
                    ->label('Фото')
                    ->disk('public_images')
                    ->visibility('public')
                    ->state(fn (Product $record) => $record->primaryImage()?->path)
                    ->square(),

                TextColumn::make('title')
                    ->label('Название')
                    ->searchable()
                    ->sortable()
                    ->wrap(),

                // Артикул — тот, что в «Ценах», «Остатках» и заказах (у товара один).
                TextColumn::make('article')
                    ->label('Артикул')
                    ->state(fn (Product $record): ?string => $record->defaultVariant()?->sku ?: $record->sku)
                    ->placeholder('—')
                    ->searchable(query: fn (Builder $query, string $search): Builder => $query->where(fn (Builder $q): Builder => $q
                        ->where('sku', 'like', '%'.$search.'%')
                        ->orWhereHas('variants', fn (Builder $v): Builder => $v->where('sku', 'like', '%'.$search.'%')))),

                TextColumn::make('lines')
                    ->label('Линейка')
                    ->state(fn (Product $record): array => collect([$record->line?->title])
                        ->merge($record->extraLines->pluck('title'))
                        ->filter()
                        ->unique()
                        ->values()
                        ->all())
                    ->badge()
                    ->placeholder('—'),
            ])
            ->filters([
                SelectFilter::make('product_line_id')
                    ->label('Линейка')
                    ->relationship('line', 'title'),
            ])
            ->recordActions([
                EditAction::make()
                    ->label('Изменить')
                    ->button(),
            ])
            ->toolbarActions([]);
    }
}
