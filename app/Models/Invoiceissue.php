<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;

class Invoiceissue extends Model
{
   protected function casts(): array
    {
        return [

            'attachment_pic' => 'array',
            'hold_until' => 'date', // Part 65
            'released_at' => 'datetime',
            'seen_at' => 'datetime', // Part 72
        ];
    }
     public function container()
    {
        return $this->belongsTo(Container::class);
    }
     public function consolidator()
    {
        return $this->belongsTo(Consolidator::class);
    }
    public function user()
    {
        return $this->belongsTo(User::class);
    }
    public function boxissue()
    {
        return $this->belongsTo(Boxissue::class);
    }
        public function invdata()
        {
            return $this->belongsTo(Invoice::class, 'invoice', 'invoice');
        }

}
