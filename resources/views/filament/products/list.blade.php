{{-- «Каталог → Товары»: App\Filament\Resources\Products\Pages\ListProducts (обновление 20). --}}
<x-filament-panels::page>
    <style>
        .lv-top { display: flex; flex-wrap: wrap; align-items: center; gap: .6rem 1rem; }
        .lv-summary { margin: 0; color: var(--gray-500); font-size: .875rem; }
        .lv-search { width: 100%; max-width: 20rem; }
        .lv-chip { min-height: 2.25rem; padding: 0 .9rem; border-radius: 999px; border: 1px solid var(--gray-300); background: #fff; font-size: .8rem; font-weight: 600; cursor: pointer; color: var(--gray-700); }
        .dark .lv-chip { background: var(--gray-900); border-color: var(--gray-700); color: var(--gray-200); }
        .lv-chip[aria-pressed="true"] { background: var(--gray-900); border-color: var(--gray-900); color: #fff; }
        .dark .lv-chip[aria-pressed="true"] { background: #fff; color: var(--gray-900); }
        .lv-bulk { display: flex; flex-wrap: wrap; align-items: center; gap: .6rem; padding: .7rem .9rem; border-radius: .75rem; background: var(--primary-50); border: 1px solid var(--primary-200); }
        .dark .lv-bulk { background: rgba(255,255,255,.04); border-color: var(--gray-700); }
        .lv-box { border: 1px solid rgba(0,0,0,.08); border-radius: .75rem; background: #fff; overflow-x: auto; }
        .dark .lv-box { background: var(--gray-900); border-color: rgba(255,255,255,.1); }
        .lv-row { display: grid; grid-template-columns: 24px minmax(170px, 1.5fr) 104px 96px 96px 140px 96px 120px 88px; gap: 0 .5rem; align-items: center; padding: .55rem .75rem; min-width: 1000px; }
        .lv-row + .lv-row { border-top: 1px solid rgba(0,0,0,.06); }
        .dark .lv-row + .lv-row { border-top-color: rgba(255,255,255,.06); }
        .lv-head { font-size: .75rem; font-weight: 600; color: var(--gray-500); background: rgba(0,0,0,.02); }
        .lv-sel { background: var(--primary-50); }
        .dark .lv-sel { background: rgba(255,255,255,.04); }
        .lv-item { display: flex; align-items: center; gap: .7rem; min-width: 0; }
        .lv-thumb { width: 44px; height: 44px; flex: none; border-radius: .5rem; overflow: hidden; background: var(--gray-100); }
        .lv-thumb img { width: 100%; height: 100%; object-fit: cover; display: block; }
        .lv-title { font-weight: 600; }
        .lv-title a:hover { text-decoration: underline; }
        .lv-sub { font-size: .75rem; color: var(--gray-500); }
        .lv-sku { font-size: .75rem; font-family: ui-monospace, Menlo, monospace; color: var(--gray-600); word-break: break-all; }
        .lv-line { display: inline-block; margin: 1px 2px 1px 0; padding: 2px 6px; border-radius: 6px; background: var(--gray-100); font-size: .68rem; font-weight: 700; color: var(--gray-700); }
        .dark .lv-line { background: var(--gray-800); color: var(--gray-200); }
        .lv-num { text-align: right; font-variant-numeric: tabular-nums; }
        .lv-input { width: 100%; min-height: 2.25rem; box-sizing: border-box; padding: 0 .5rem; border: 1px solid var(--gray-300); border-radius: .5rem; background: #fff; text-align: right; font-variant-numeric: tabular-nums; }
        .dark .lv-input { background: var(--gray-800); border-color: var(--gray-600); color: #fff; }
        .lv-input.lv-changed { background: #fef3c7; border-color: #d97706; }
        .dark .lv-input.lv-changed { background: rgba(217,119,6,.2); }
        .lv-input.lv-invalid { border-color: var(--danger-600); }
        .lv-disc { display: flex; gap: .3rem; }
        .lv-disc select { min-height: 2.25rem; border: 1px solid var(--gray-300); border-radius: .5rem; background: #fff; padding: 0 .3rem; }
        .dark .lv-disc select { background: var(--gray-800); border-color: var(--gray-600); color: #fff; }
        .lv-badge { display: inline-block; padding: 2px 8px; border-radius: 999px; font-size: .75rem; font-weight: 600; }
        .lv-badge-success { background: #dcfce7; color: #166534; }
        .lv-badge-gray { background: var(--gray-100); color: var(--gray-600); }
        .lv-badge-danger { background: #fee2e2; color: #991b1b; }
        .lv-badge-sale { background: #ffedd5; color: #9a3412; }
        .lv-small { font-size: .72rem; color: var(--gray-500); }
        .lv-strike { font-size: .75rem; color: var(--gray-500); text-decoration: line-through; }
        .lv-error { margin-top: .2rem; font-size: .72rem; text-align: left; color: var(--danger-600); }
        .lv-empty { padding: 2rem 1rem; text-align: center; color: var(--gray-500); }
        .lv-bar { position: sticky; bottom: 0; z-index: 20; display: flex; flex-wrap: wrap; justify-content: flex-end; align-items: center; gap: .75rem; padding: .75rem 1rem; border: 1px solid rgba(0,0,0,.08); border-radius: .75rem; background: #fff; box-shadow: 0 -6px 16px rgba(0,0,0,.05); }
        .dark .lv-bar { background: var(--gray-900); border-color: rgba(255,255,255,.1); }
        .lv-bar-note { margin-right: auto; font-size: .85rem; color: var(--gray-600); }
    </style>

    <div
        id="lv-products"
        data-changed="{{ $changedRows }}"
        x-data
        x-init="window.addEventListener('beforeunload', (event) => { if (Number(document.getElementById('lv-products')?.dataset.changed || 0) > 0) { event.preventDefault(); event.returnValue = ''; } })"
        style="display: grid; gap: 1rem;"
    >
        <p class="lv-summary">{{ $summary }}</p>

        <div class="lv-top">
            <div class="lv-search">
                <x-filament::input.wrapper prefix-icon="heroicon-m-magnifying-glass">
                    <x-filament::input type="search" wire:model.live.debounce.300ms="search" placeholder="Поиск по названию или артикулу" autocomplete="off" />
                </x-filament::input.wrapper>
            </div>
            <div role="group" aria-label="Линейка" style="display: flex; flex-wrap: wrap; gap: .4rem;">
                <button type="button" class="lv-chip" wire:click="setLine('')" aria-pressed="{{ $line === '' ? 'true' : 'false' }}">Все</button>
                @foreach ($lines as $productLine)
                    <button type="button" class="lv-chip" wire:click="setLine('{{ $productLine->code }}')" aria-pressed="{{ $line === $productLine->code ? 'true' : 'false' }}">{{ $productLine->title }}</button>
                @endforeach
            </div>
        </div>

        @if (count($selected) > 0)
            <div class="lv-bulk">
                <strong>Выбрано: {{ count($selected) }}</strong>
                <label for="lv-bulk-kind">Изменить</label>
                <select id="lv-bulk-kind" wire:model.live="bulkKind" style="min-height: 2.25rem; border: 1px solid var(--gray-300); border-radius: .5rem; padding: 0 .5rem;">
                    @foreach ($bulkKinds as $value => $label)
                        <option value="{{ $value }}">{{ $label }}</option>
                    @endforeach
                </select>
                @if ($bulkKind !== 'no_discount')
                    <input type="text" inputmode="decimal" wire:model="bulkValue" aria-label="Значение" class="lv-input" style="width: 7rem;" placeholder="{{ str_starts_with($bulkKind, 'stock') ? 'шт.' : (str_ends_with($bulkKind, 'percent') ? '%' : '₽') }}">
                @endif
                @if (str_starts_with($bulkKind, 'discount_'))
                    <label for="lv-bulk-until" class="lv-small">до (необязательно)</label>
                    <input id="lv-bulk-until" type="date" wire:model="bulkUntil" class="lv-input" style="width: 10rem; text-align: left;">
                @endif
                <x-filament::button wire:click="applyBulk">Применить к выбранным</x-filament::button>
                <x-filament::link tag="button" wire:click="clearSelection">Снять выбор</x-filament::link>
                @error('bulkValue') <span class="lv-error">{{ $message }}</span> @enderror
            </div>
        @endif

        <div class="lv-box">
            <div class="lv-row lv-head">
                <div><input type="checkbox" wire:click="toggleAll" @checked($allSelected) aria-label="Выбрать все" style="width: 1rem; height: 1rem;"></div>
                <div>Товар</div>
                <div>Артикул</div>
                <div>Линейка</div>
                <div class="lv-num">Цена, ₽</div>
                <div class="lv-num">Скидка</div>
                <div class="lv-num">На сайте</div>
                <div class="lv-num">Остаток · статус</div>
                <div></div>
            </div>

            @forelse ($rows as $row)
                @php($id = $row['id'])
                <div class="lv-row {{ in_array((string) $id, $selected, true) ? 'lv-sel' : '' }}" wire:key="lv-row-{{ $id }}">
                    <div><input type="checkbox" value="{{ $id }}" wire:model.live="selected" aria-label="Выбрать: {{ $row['title'] }} {{ $row['sub'] }}" style="width: 1rem; height: 1rem;"></div>
                    <div class="lv-item">
                        <span class="lv-thumb">
                            @if ($row['photo'])
                                {{-- Лёгкая копия, если есть; иначе файл с диска картинок, как раньше в списке. --}}
                                <img src="{{ \App\Support\Media::has($row['photo']) ? \App\Support\Media::src($row['photo'], 400) : \Illuminate\Support\Facades\Storage::disk('public_images')->url($row['photo']) }}" alt="" width="44" height="44" loading="lazy" decoding="async">
                            @endif
                        </span>
                        <div style="min-width: 0;">
                            <div class="lv-title">@if ($row['editUrl'])<a href="{{ $row['editUrl'] }}">{{ $row['title'] }}</a>@else{{ $row['title'] }}@endif</div>
                            <div class="lv-sub">{{ $row['sub'] }}</div>
                        </div>
                    </div>
                    <div class="lv-sku">{{ $row['sku'] }}</div>
                    <div>@foreach ($row['lines'] as $lineTitle)<span class="lv-line">{{ $lineTitle }}</span>@endforeach</div>

                    @if ($editing)
                        <div class="lv-num">
                            <input type="text" inputmode="decimal" wire:model.blur="values.{{ $id }}.price" aria-label="Цена, ₽: {{ $row['sku'] }}" placeholder="нет цены"
                                   class="lv-input {{ in_array('price', $row['changed'], true) ? 'lv-changed' : '' }} {{ $errors->has("values.$id.price") ? 'lv-invalid' : '' }}">
                            @error("values.$id.price") <p class="lv-error">{{ $message }}</p> @enderror
                        </div>
                        <div class="lv-num">
                            <div class="lv-disc">
                                <input type="text" inputmode="decimal" wire:model.blur="values.{{ $id }}.discount" aria-label="Скидка: {{ $row['sku'] }}" placeholder="0"
                                       class="lv-input {{ array_intersect(['discount', 'kind', 'until'], $row['changed']) ? 'lv-changed' : '' }} {{ $errors->has("values.$id.discount") ? 'lv-invalid' : '' }}">
                                <select wire:model.live="values.{{ $id }}.kind" aria-label="Скидка в процентах или рублях: {{ $row['sku'] }}">
                                    <option value="percent">%</option>
                                    <option value="amount">₽</option>
                                </select>
                            </div>
                            @if ($row['untilTxt'])<div class="lv-small">{{ $row['untilTxt'] }}</div>@endif
                            @error("values.$id.discount") <p class="lv-error">{{ $message }}</p> @enderror
                            @error("values.$id.until") <p class="lv-error">{{ $message }}</p> @enderror
                        </div>
                    @else
                        <div class="lv-num">{{ $row['priceTxt'] }}</div>
                        <div class="lv-num">
                            @if ($row['discountTxt'])
                                <span class="lv-badge lv-badge-sale">{{ $row['discountTxt'] }}</span>
                                @if ($row['untilTxt'])<div class="lv-small">{{ $row['untilTxt'] }}</div>@endif
                            @else
                                <span class="lv-small">—</span>
                            @endif
                        </div>
                    @endif

                    <div class="lv-num">
                        <div style="font-weight: 700;">{{ $row['finalTxt'] }}</div>
                        @if ($row['oldTxt'])<div class="lv-strike">{{ $row['oldTxt'] }}</div>@endif
                    </div>

                    @if ($editing)
                        <div class="lv-num">
                            <input type="text" inputmode="numeric" wire:model.blur="values.{{ $id }}.stock" aria-label="Остаток, шт.: {{ $row['sku'] }}"
                                   class="lv-input {{ in_array('stock', $row['changed'], true) ? 'lv-changed' : '' }} {{ $errors->has("values.$id.stock") ? 'lv-invalid' : '' }}">
                            @error("values.$id.stock") <p class="lv-error">{{ $message }}</p> @enderror
                            <div style="margin-top: .25rem;"><span class="lv-badge lv-badge-{{ $row['status'][1] }}">{{ $row['status'][0] }}</span></div>
                            @if ($row['reserved'] > 0)<div class="lv-small">резерв {{ $row['reserved'] }}</div>@endif
                        </div>
                    @else
                        <div class="lv-num">
                            <div>{{ $row['stockTxt'] }}</div>
                            <div style="margin-top: .2rem;"><span class="lv-badge lv-badge-{{ $row['status'][1] }}">{{ $row['status'][0] }}</span></div>
                            @if ($row['reserved'] > 0)<div class="lv-small">резерв {{ $row['reserved'] }}</div>@endif
                        </div>
                    @endif

                    <div>
                        @if ($row['editUrl'])
                            <x-filament::button tag="a" :href="$row['editUrl']" color="gray" size="sm">Изменить</x-filament::button>
                        @endif
                    </div>
                </div>
            @empty
                <div class="lv-empty">{{ trim($search) === '' && $line === '' ? 'Товаров пока нет — нажмите «Новый товар».' : 'Ничего не нашлось.' }}</div>
            @endforelse
        </div>

        @if ($editing)
            <div class="lv-bar">
                <span class="lv-bar-note">{{ $changedRows > 0 ? 'Изменено строк: '.$changedRows.'. Жёлтым — что поменяли. Сохраните — и на сайте сразу обновится.' : 'Правьте цену, скидку и остаток прямо в таблице. Скидка — в % или ₽.' }}</span>
                <x-filament::button color="gray" wire:click="cancelEditing" wire:loading.attr="disabled">Отмена</x-filament::button>
                <x-filament::button wire:click="save" wire:loading.attr="disabled" wire:target="save">Сохранить</x-filament::button>
            </div>
        @endif
    </div>
</x-filament-panels::page>
