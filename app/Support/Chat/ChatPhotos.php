<?php

namespace App\Support\Chat;

use App\Support\Photos\PhotoShrinker;
use App\Support\Photos\Storage\PhotoFolders;
use App\Models\User;
use Illuminate\Http\UploadedFile;
use Illuminate\Support\Facades\Storage;
use Illuminate\Support\Str;

/**
 * Part 51: a chat photo. The phone already made it small (about 1600 px, JPEG); here it is made small again if needed,
 * turned upright, and saved on the photo disk, which goes to R2 when Settings › Photo storage is set up.
 */
class ChatPhotos
{
    public const MAX_SIDE = 1600;

    public static function store(UploadedFile $file): string
    {
        $bytes = static::shrink((string) file_get_contents($file->getRealPath()));
        $path = PhotoFolders::dir('chat', 'msg', now()).'/'.Str::uuid().'.jpg';
        Storage::disk('box')->put($path, $bytes);

        return $path;
    }

    /** Part 52: a photo this person just took in the Scan app, copied into the chat (the box photo stays as it is). */
    public static function fromBoxPhoto(int $id, User $u): ?string
    {
        $p = \App\Models\BoxPhoto::find($id);
        if (! $p || (int) $p->user_id !== $u->id || ! $p->path || ! Storage::disk('box')->exists($p->path)) {
            return null;
        }
        $path = PhotoFolders::dir('chat', 'msg', now()).'/'.Str::uuid().'.jpg';
        Storage::disk('box')->copy($p->path, $path);

        return $path;
    }

    public static function shrink(string $bytes): string
    {
        if (! function_exists('imagecreatefromstring') || ! ($src = @imagecreatefromstring($bytes))) {
            return $bytes;
        }
        $src = PhotoShrinker::upright($src, PhotoShrinker::orientation($bytes));
        $w = imagesx($src);
        $h = imagesy($src);
        $scale = min(1, self::MAX_SIDE / max($w, $h));
        $img = imagecreatetruecolor(max(1, (int) round($w * $scale)), max(1, (int) round($h * $scale)));
        imagecopyresampled($img, $src, 0, 0, 0, 0, imagesx($img), imagesy($img), $w, $h);
        imagedestroy($src);
        ob_start();
        imagejpeg($img, null, 78);
        imagedestroy($img);

        return (string) ob_get_clean();
    }
}
