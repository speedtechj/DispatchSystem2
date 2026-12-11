<?php

namespace App\Mail;

use Illuminate\Bus\Queueable;
use Illuminate\Mail\Mailable;
use Illuminate\Mail\Mailables\Content;
use Illuminate\Mail\Mailables\Envelope;
use Illuminate\Mail\Mailables\Headers;

/** Part 75 (board 112): the damage email to the consolidator, the photos shown inside and attached. */
class DamageMail extends Mailable
{
    use Queueable;

    /** @param array<int, array{name: string, data: string}> $photos the photo files (shown inside the email and kept as attachments) */
    public function __construct(public string $subjectLine, public string $body, public array $photos = [], public ?string $note = null, public string $kind = 'damage') {}

    public function envelope(): Envelope
    {
        return new Envelope(subject: $this->subjectLine);
    }

    public function headers(): Headers
    {
        return new Headers(text: ['X-DS-Kind' => $this->kind]);
    }

    public function content(): Content
    {
        return new Content(view: 'mail.damage');
    }
}
