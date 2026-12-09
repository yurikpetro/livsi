{{-- Редактор товара (обновление 19): левая колонка с фото не уезжает при прокрутке,
     тонкие разделители и подзаголовки внутри «Основной информации». Своей темы у
     админки нет, поэтому стили здесь, а не в Tailwind. --}}
<style>
    @media (min-width: 1024px) {
        .fi-grid-col:has(> .fi-sc-component > .livsi-editor-photos) { position: sticky; top: 5rem; align-self: start; max-height: calc(100vh - 6rem); overflow-y: auto; }
    }
    .livsi-editor-divider { border: 0; border-top: 1px solid rgba(0, 0, 0, .1); margin: .25rem 0; }
    .dark .livsi-editor-divider { border-top-color: rgba(255, 255, 255, .1); }
    .livsi-editor-subheading { font-size: .875rem; font-weight: 600; margin: 0; }
    .livsi-main-photo { width: 100%; aspect-ratio: 1 / 1; object-fit: cover; border-radius: .5rem; background: rgba(0, 0, 0, .04); display: block; }
    .livsi-main-photo-empty { display: flex; align-items: center; justify-content: center; text-align: center; padding: 1rem; font-size: .8rem; opacity: .6; }
    .livsi-photo-caption { font-size: .75rem; opacity: .65; margin: .35rem 0 0; }
    .product-recommendation-option { font-weight: 400; }
    .livsi-pricing { border: 2px solid var(--primary-300, #86efac); }
    .livsi-pricing-summary { padding: .7rem .9rem; border-radius: .6rem; background: rgba(0, 0, 0, .03); font-size: .9rem; }
    .dark .livsi-pricing-summary { background: rgba(255, 255, 255, .05); }
</style>
