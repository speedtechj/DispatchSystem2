<?php

use App\Models\Companyprofile;
use App\Support\Branding;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Mail\Events\MessageSent;
use Illuminate\Support\Facades\Event;
use Illuminate\Support\Facades\Mail;

uses(RefreshDatabase::class);

beforeEach(function () {
    Companyprofile::create([
        'company_name' => 'iCargo Xpress', 'company_address' => '1 Main St', 'company_barangay' => 'Poblacion', 'company_city' => 'Makati',
        'company_province' => 'Metro Manila', 'company_zipcode' => '1200', 'company_email' => 'info@example.com',
        'company_mobile_no' => '09171112222', 'company_office_no' => '0281112222',
    ]);
});

it('uses the Company info name when the sender name is still Laravel or empty', function () {
    config(['mail.from.name' => 'Laravel']);
    expect(Branding::mailName())->toBe('iCargo Xpress')
        ->and(Branding::mailName(''))->toBe('iCargo Xpress')
        ->and(Branding::mailName('Cavite Dispatch'))->toBe('Cavite Dispatch');
});

it('sends no email as "Laravel"', function () {
    config(['mail.default' => 'array', 'mail.from.name' => 'Laravel', 'mail.from.address' => 'noreply@example.com']);
    $seen = null;
    Event::listen(MessageSent::class, function (MessageSent $e) use (&$seen) {
        $seen = $e->message->getFrom()[0];
    });

    Mail::raw('hello', fn ($m) => $m->to('a@example.com')->subject('Test'));

    expect($seen->getName())->toBe('iCargo Xpress')->and($seen->getAddress())->toBe('noreply@example.com');
});

it('keeps a sender name that was set on purpose', function () {
    config(['mail.default' => 'array', 'mail.from.name' => 'Cavite Dispatch', 'mail.from.address' => 'noreply@example.com']);
    $seen = null;
    Event::listen(MessageSent::class, function (MessageSent $e) use (&$seen) {
        $seen = $e->message->getFrom()[0];
    });

    Mail::raw('hello', fn ($m) => $m->to('a@example.com')->subject('Test'));

    expect($seen->getName())->toBe('Cavite Dispatch');
});
