<?php

use Illuminate\Foundation\Inspiring;
use Illuminate\Support\Facades\Artisan;
use Illuminate\Support\Facades\Schedule;

Artisan::command('inspire', function () {
    $this->comment(Inspiring::quote());
})->purpose('Display an inspiring quote');

Schedule::command('orders:expire-reserves')->everyFiveMinutes()->withoutOverlapping();
Schedule::command('shipments:process')->everyMinute()->withoutOverlapping();

// Прямые службы доставки: пункты выдачи — ночью по Москве, когда заказов
// почти нет; статусы отправлений — каждые 15 минут.
Schedule::command('delivery:points')->dailyAt('00:20')->withoutOverlapping(120);
Schedule::command('delivery:statuses')->everyFifteenMinutes()->withoutOverlapping(30);
// Посылки возвратов от покупателей: где они и пришли ли к нам.
Schedule::command('returns:sync')->everyThirtyMinutes()->withoutOverlapping(30);
// Изменившиеся страницы — Яндексу (IndexNow), пачкой раз в 10 минут.
Schedule::command('seo:indexnow')->everyTenMinutes()->withoutOverlapping(10);
// «Обновить пункты выдачи» в админке: заявку забираем раз в минуту.
Schedule::command('delivery:points --requested')->everyMinute()->withoutOverlapping(60)->runInBackground();
// Второй чек «полный расчёт» с КИЗ полученным заказам; итог чеков и возвратов в обработке.
Schedule::command('receipts:sync')->everyFiveMinutes()->withoutOverlapping(10);
// Рассылки клиентам: по 30 писем в минуту.
Schedule::command('mailings:send')->everyMinute()->withoutOverlapping(10);
// «Аналитика сайта»: доступ к Метрике и Вебмастеру продлевается сам за месяц до конца.
Schedule::command('analytics:token')->dailyAt('01:40')->withoutOverlapping(10);
// SEO-автопилот — каждое утро в 06:10 МСК; недельная сводка — по понедельникам в 09:40 МСК.
Schedule::command('seo:autopilot')->dailyAt('03:10')->withoutOverlapping(30);
Schedule::command('seo:weekly')->weeklyOn(1, '06:40')->withoutOverlapping(10);
// Скидки с последним днём в прошлом (по Москве) снимаются сами: цена возвращается к прежней.
Schedule::command('catalog:end-discounts')->hourlyAt(5)->withoutOverlapping(10);
// Фото, загруженные из админки (товары, отзывы, «Ты и LIVSI»), получают лёгкие WebP/JPEG-копии.
Schedule::command('images:optimize')->everyTenMinutes()->withoutOverlapping(30)->runInBackground();
