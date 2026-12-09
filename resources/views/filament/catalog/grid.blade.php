{{-- «Каталог → Цены» и «Каталог → Остатки»: App\Filament\Pages\Catalog\CatalogGridPage. --}}
<x-filament-panels::page>
    <style>
        .lv-grid-top { display: flex; flex-wrap: wrap; align-items: center; justify-content: space-between; gap: .75rem 1.5rem; }
        .lv-grid-search { width: 100%; max-width: 22rem; }
        .lv-grid-hint { font-size: .875rem; color: var(--gray-500); margin: 0; }
        .lv-grid { border: 1px solid rgba(0, 0, 0, .08); border-radius: .75rem; overflow: hidden; background: #fff; }
        .dark .lv-grid { background: var(--gray-900); border-color: rgba(255, 255, 255, .1); }
        .lv-grid-row { display: grid; grid-template-columns: minmax(0, 1fr) 13rem; align-items: center; gap: 1rem; padding: .55rem 1rem; }
        .lv-grid-row + .lv-grid-row { border-top: 1px solid rgba(0, 0, 0, .06); }
        .dark .lv-grid-row + .lv-grid-row { border-top-color: rgba(255, 255, 255, .06); }
        .lv-grid-head { font-size: .75rem; font-weight: 600; color: var(--gray-500); background: rgba(0, 0, 0, .02); padding-top: .65rem; padding-bottom: .65rem; }
        .dark .lv-grid-head { background: rgba(255, 255, 255, .03); }
        .lv-grid-item { display: flex; align-items: center; gap: .75rem; min-width: 0; }
        .lv-grid-thumb { width: 44px; height: 44px; flex: none; object-fit: cover; border-radius: .5rem; background: var(--gray-100); }
        .dark .lv-grid-thumb { background: var(--gray-800); }
        .lv-grid-sku { font-weight: 600; font-variant-numeric: tabular-nums; }
        .lv-grid-title { display: block; font-size: .8rem; color: var(--gray-500); white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
        .lv-grid-title:hover { text-decoration: underline; }
        .lv-grid-value { text-align: right; font-variant-numeric: tabular-nums; }
        .lv-grid-value input { text-align: right; }
        .lv-grid-muted { color: var(--gray-400); }
        .lv-grid-error { margin-top: .25rem; font-size: .8rem; text-align: left; color: var(--danger-600); }
        .lv-grid-empty { padding: 2rem 1rem; text-align: center; color: var(--gray-500); }
        .lv-grid-bar { position: sticky; bottom: 0; z-index: 20; display: flex; justify-content: flex-end; align-items: center; gap: .75rem; padding: .75rem 1rem; border: 1px solid rgba(0, 0, 0, .08); border-radius: .75rem; background: #fff; box-shadow: 0 -6px 16px rgba(0, 0, 0, .05); }
        .dark .lv-grid-bar { background: var(--gray-900); border-color: rgba(255, 255, 255, .1); }
        .lv-grid-bar-note { margin-right: auto; font-size: .85rem; color: var(--gray-500); }
        @media (max-width: 640px) { .lv-grid-row { grid-template-columns: minmax(0, 1fr) 8.5rem; gap: .75rem; } }
    </style>

    @php($hint = $this->inputHint())
    <div
        x-data="{ dirty: false }"
        x-on:input="if ($wire.editing) dirty = true"
        x-on:catalog-grid-clean.window="dirty = false"
        x-init="window.addEventListener('beforeunload', (event) => { if (dirty) { event.preventDefault(); event.returnValue = ''; } })"
        style="display: grid; gap: 1rem;"
    >
        <div class="lv-grid-top">
            <div class="lv-grid-search">
                <x-filament::input.wrapper prefix-icon="heroicon-m-magnifying-glass">
                    <x-filament::input type="search" wire:model.live.debounce.300ms="search" placeholder="Поиск по артикулу" autocomplete="off" />
                </x-filament::input.wrapper>
            </div>
            @if ($this->hint() !== '')
                <p class="lv-grid-hint">{{ $this->hint() }}</p>
            @endif
        </div>

        <div class="lv-grid">
            <div class="lv-grid-row lv-grid-head">
                <div>Артикул</div>
                <div class="lv-grid-value">{{ $this->valueLabel() }}</div>
            </div>

            @forelse ($rows as $variant)
                @php($image = $variant->product?->primaryImage())
                <div class="lv-grid-row" wire:key="catalog-row-{{ $variant->id }}">
                    <div class="lv-grid-item">
                        @if ($image)
                            <img class="lv-grid-thumb" src="{{ asset($image->path) }}" alt="" width="44" height="44" loading="lazy">
                        @else
                            <span class="lv-grid-thumb"></span>
                        @endif
                        <div style="min-width: 0;">
                            <div class="lv-grid-sku">{{ $variant->sku }}</div>
                            <a class="lv-grid-title" href="{{ $editUrl($variant) }}">{{ $variant->product?->title }}</a>
                        </div>
                    </div>
                    <div class="lv-grid-value">
                        @if ($editing)
                            <x-filament::input.wrapper :valid="! $errors->has('values.'.$variant->id)">
                                <x-filament::input
                                    type="number"
                                    wire:model="values.{{ $variant->id }}"
                                    :step="$hint['step']"
                                    :min="$hint['min']"
                                    :inputmode="$hint['inputmode']"
                                    :placeholder="$hint['placeholder'] ?? null"
                                    :aria-label="$this->valueLabel().' — '.$variant->sku"
                                />
                            </x-filament::input.wrapper>
                            @error('values.'.$variant->id)
                                <p class="lv-grid-error">{{ $message }}</p>
                            @enderror
                        @else
                            @php($shown = $this->displayValue($variant))
                            @if ($shown === '')
                                <span class="lv-grid-muted">нет цены</span>
                            @elseif ($shown === '0')
                                <span class="lv-grid-muted">0</span>
                            @else
                                {{ $shown }}
                            @endif
                        @endif
                    </div>
                </div>
            @empty
                <div class="lv-grid-empty">
                    {{ trim($search) === '' ? 'Артикулов пока нет. Они появляются, когда товар сохранён в «Товарах».' : 'Ничего не нашлось по «'.trim($search).'».' }}
                </div>
            @endforelse
        </div>

        <div class="lv-grid-bar">
            @if ($editing)
                <span class="lv-grid-bar-note">Меняйте сразу несколько строк — сохранятся все изменения.</span>
                <x-filament::button color="gray" wire:click="cancelEditing" wire:loading.attr="disabled">Отмена</x-filament::button>
                <x-filament::button wire:click="save" wire:loading.attr="disabled" wire:target="save">Сохранить</x-filament::button>
            @else
                <x-filament::button icon="heroicon-m-pencil-square" wire:click="startEditing" wire:loading.attr="disabled">Редактировать</x-filament::button>
            @endif
        </div>
    </div>
</x-filament-panels::page>
