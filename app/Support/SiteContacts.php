<?php

namespace App\Support;

use App\Models\SellerProfile;
use App\Models\Setting;

/**
 * Контакты и соцсети, которые видит покупатель: в подвале и на «Контактах».
 * Всё правится в админке: «Настройки сайта» → «Контакты и соцсети на сайте».
 * Пустое поле на сайте не показывается.
 */
final class SiteContacts
{
    /** Ключ настройки → подпись на сайте, в этом порядке. */
    public const SOCIALS = [
        'telegram_url' => 'Telegram',
        'whatsapp_url' => 'WhatsApp',
        'max_url' => 'MAX',
        'vk_url' => 'VK',
        'instagram_url' => 'Instagram',
        'youtube_url' => 'YouTube',
        'dzen_url' => 'Дзен',
        'tiktok_url' => 'TikTok',
    ];

    /** Мессенджеры: на «Контактах» у них кнопка «Написать», у соцсетей — «Открыть». */
    public const MESSENGERS = ['telegram_url', 'whatsapp_url', 'max_url'];

    /** Пометка к Instagram: на российских сайтах её ставят рядом со ссылкой. */
    public const META_NOTE = 'Instagram принадлежит компании Meta, деятельность которой признана экстремистской и запрещена в России.';

    /** Телефон для покупателей; пусто в настройках — телефон продавца. */
    public static function phone(?SellerProfile $seller = null): ?string
    {
        $phone = trim((string) Setting::get('site_phone', ''));

        return $phone !== '' ? $phone : ($seller?->phone ?: null);
    }

    public static function phoneHref(string $phone): string
    {
        return 'tel:'.preg_replace('/[^\d+]/', '', $phone);
    }

    /** Почта для покупателей; пусто — почта продавца, потом почта для заявок. */
    public static function email(?SellerProfile $seller = null): ?string
    {
        $email = trim((string) Setting::get('site_email', ''));

        return $email !== '' ? $email : ($seller?->email ?: (Setting::get('manager_email') ?: null));
    }

    /**
     * Заполненные соцсети и мессенджеры: ключ настройки → [подпись, ссылка].
     *
     * @return array<string, array{label: string, url: string, messenger: bool}>
     */
    public static function socials(): array
    {
        $out = [];
        foreach (self::SOCIALS as $key => $label) {
            $url = trim((string) Setting::get($key, ''));
            if (preg_match('#^https?://[^\s/]+\.[^\s]+$#i', $url) === 1) {
                $out[$key] = ['label' => $label, 'url' => $url, 'messenger' => in_array($key, self::MESSENGERS, true)];
            }
        }

        return $out;
    }
}
