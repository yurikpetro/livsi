<?php

namespace App\Console\Commands;

use App\Models\ProductImage;
use App\Models\Review;
use App\Models\UgcItem;
use App\Support\ImageDerivatives;
use App\Support\Media;
use Illuminate\Console\Attributes\Description;
use Illuminate\Console\Attributes\Signature;
use Illuminate\Console\Command;

/**
 * Лёгкие копии (WebP и JPEG нескольких ширин) для фото, загруженных из
 * админки: товары, отзывы на главной, «Ты и LIVSI». Без них сайт отдаёт
 * исходник — фото на 3–6 МБ, и главная грузится долго.
 *
 * Берёт только картинки, у которых копий ещё нет, поэтому повторный запуск
 * дешёвый: по расписанию раз в 10 минут доделывает новые загрузки.
 */
#[Signature('images:optimize {--dry-run : Только показать, сколько картинок без копий}')]
#[Description('Сделать лёгкие копии фото, загруженных из админки')]
class ImagesOptimize extends Command
{
    private const IMAGE_EXTENSIONS = ['png', 'jpg', 'jpeg', 'webp', 'gif'];

    public function handle(): int
    {
        if (! $this->option('dry-run') && ! ImageDerivatives::available()) {
            $this->warn('В PHP нет GD с WebP — копии сделать нельзя, сайт отдаёт исходники.');

            return self::SUCCESS;
        }

        $paths = collect()
            ->merge(ProductImage::query()->pluck('path'))
            ->merge(Review::query()->whereNotNull('image_path')->pluck('image_path'))
            ->merge(UgcItem::query()->pluck('image_path'))
            ->merge(UgcItem::query()->get()->flatMap(fn (UgcItem $item): array => array_column(array_filter($item->galleryMedia(), fn (array $m): bool => $m['type'] === 'image'), 'path')))
            ->filter(fn ($path): bool => is_string($path) && $path !== '' && ! str_contains($path, '..'))
            ->unique()
            ->filter(fn (string $path): bool => in_array(strtolower(pathinfo($path, PATHINFO_EXTENSION)), self::IMAGE_EXTENSIONS, true)
                && ! Media::has($path)
                && is_file(public_path($path)))
            ->values();

        if ($this->option('dry-run')) {
            $this->info('Картинок без копий: '.$paths->count());

            return self::SUCCESS;
        }

        $made = 0;
        foreach ($paths as $path) {
            if (ImageDerivatives::make($path, ImageDerivatives::PRODUCT_WIDTHS)) {
                $made++;
            }
        }
        $this->info('Сделаны копии для картинок: '.$made.' из '.$paths->count());

        return self::SUCCESS;
    }
}
