{{-- «Главное фото» в редакторе товара: первое фото из списка ниже. --}}
@php
    $image = $getRecord()?->images()->orderBy('sort')->first();
@endphp
<div>
    <p class="livsi-editor-subheading">Главное фото</p>
    @if ($image)
        <img src="{{ asset($image->path) }}" alt="" class="livsi-main-photo" style="margin-top: .5rem">
    @else
        <div class="livsi-main-photo livsi-main-photo-empty" style="margin-top: .5rem">Загрузите фото ниже — первое станет главным</div>
    @endif
    <p class="livsi-photo-caption">Миниатюры и порядок — ниже. После сохранения главным станет первое фото.</p>
</div>
