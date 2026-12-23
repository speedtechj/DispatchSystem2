#!/usr/bin/env bash
#
# Dispatch System — Part 121h: pickup receipt on one page
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part121h-pickup-receipt-fit.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 1 files"

# ---------------------------------------------------------------- resources/views/invoices/pdfinvoice.blade.php
mkdir -p 'resources/views/invoices'
cat > 'resources/views/invoices/pdfinvoice.blade.php' <<'DISPATCH_FILE_END_0'
<!DOCTYPE html>
<html>

<head>
    <meta charset="UTF-8">
    <title>{{ $invoice->invoice}} Delivery Receipt</title>
    <style>
        body {
            font-family: Arial, Helvetica, sans-serif;
            font-weight:bold;
            box-sizing: border-box;
        }

        .logo-left {
            width: 150px;
            height: 50px;
            margin: 0px;
            padding: 0px;
        }

        .logo-center {
            width: 150px;
            height: 50px;
            margin: 0px;
            padding: 0px;
        }

        .table-main,
        .table-inner {
            width: 100%;
            border-collapse: collapse;

        }

        .table-main td,
        .table-inner td {
            /* border: 1px solid #ccc;  */
            padding: 4px;
            text-align: left;
            /* vertical-align: top; */
            vertical-align: middle;
        }

        /* Inner table column widths */
        .table-inner.two-col td {
            font-size: 12px;
            font-weight: bold;
            font-family: Arial, Helvetica, sans-serif;
            width: 50%;
        }

        .td-head {
            font-weight: bold;
            margin-bottom: 4px;
            /* space between head and content */
        }

        .table-inner.three-col td {
            vertical-align:top;
            width: 33.33%;
        }

        .table-inner.one-col td {
            color: red;
            width: 100%;
        }

        .half {
            width: 100;
            height: 50%;
            /* border: 1px solid #000; just to see the border */
            box-sizing: border-box;
            padding: 15px;
        }

        .cut-guide {
            /* position: absolute; */
            top: 50%;
            left: 0;
            width: 100%;
            border-top: 2px dashed #000;
            text-align: center;
            font-size: 12px;
            color: #555;
        }

        .page-container {
            width: 100%;
            /* set the desired page width */
            margin: 0 auto;
            /* horizontally center */
            background-color: #fff;
            position: relative;
            display: flex;
            flex-direction: column;
          /* //  padding-top: 5px; */
            /* optional padding */
        }

        .line {
            display: inline-block;
            width: 120px;
            /* set underline length */
            border-bottom: 1px solid #000;
            margin-left: 5px;
            text-align:left;
        }
    </style>
</head>

<body>

    
    <div class="page-container">
        <!-- section 1 -->
        <div class="half">
            <table class="table-main">

                <table class="table-inner three-col">
                    <td>
                        @if($consolidator?->logo)<img class="logo-left" src="{{ public_path('storage/'.$consolidator->logo) }}" alt="logo" />@endif<br>
                        <span style="font-size:12px !important;"> {{$consolidator?->website }}<br>
                            {{ $consolidator?->email }}<br>
                           {{$consolidator?->mobile_no}}</span>
                    </td>
                    <td style="text-align:center;">
                        <img class="logo-center" src="{{ public_path('storage/logo/icargologo.png') }}"
                            alt="logo" /><br>
                       <span style="font-size:18px;font-weight:bold;">DELIVERY RECEIPT</span>{{-- Part 121: pickup stamp --}}@if (! empty($signed['stamp'])){{-- Part 121h: one line, so the signatures stay on the same page --}}<br><span style="display:inline-block;margin-top:2px;border:2px solid {{ $signed['stamp_color'] ?? '#1f8a5b' }};color:{{ $signed['stamp_color'] ?? '#1f8a5b' }};border-radius:5px;padding:0 6px;font-size:10px;font-weight:bold;white-space:nowrap;">{{ $signed['stamp'] }}@if (! empty($signed['stamp_at'])) · {{ $signed['stamp_at'] }}@endif</span>@endif
                       <br>
                       <span style="font-size:15px;font-weight:bold;">TRACKING NO.<span style="font-size:25px;font-weight:bold;text-decoration:underline"> {{$invoice->invoice}}</span></span>
                    </td>
                    <td style="font-size:12px !important">
                        www.icargoxpress.net<br>
                        Unit D, Riverside, Tanzang Luma VI, Imus City, Cavite 4103 <br>
                        046-8510819/09173142634<br>
                        inquiries@icargoxpress.com</span>
                        <div id="barcode" class="padding:10px">{!!  DNS1D::getBarcodeHTML("$invoice->invoice", 'C39',2,40, 'black',true) !!}</div>
                    </td>
                    </tr>
                </table>

            </table>
            <table class="table-main">
                <tr>
                    <!-- First main td: split into 2 -->
                    <td>
                        <table class="table-inner two-col">
                            <tr>
                                <td class="td-head">SENDER INFORMATION</td>
                            </tr>
                        
                                <td>NAME<span style="text-align:center; margin-left:5px;border-bottom: 1px solid #000;">{{ $invoice->sender_name ?? '' }}</span></td>
                            </tr>
                            {{-- <tr>
                                <td>TRACKING NO<span class="line">{{ $invoice->invoice ?? '' }}</span></td>
                            </tr> --}}
                            <tr>
                                <td>ORIGIN<span style="text-align:center; margin-left:5px;border-bottom: 1px solid #000;">{{$consolidator?->company_name ?? '' }}</span></td>
                            </tr>
                            <tr>
                                <td>BATCH NO<span class="line">{{ $invoice->batchno ?? '' }}</span></td>
                            </tr>
                            <tr>
                                <td>BOX TYPE<span class="line">{{ $invoice->boxtype ?? '' }}</span> </td>
                            </tr>
                        </table>
                    </td>

                    <!-- Second main td: split into 2 -->
                    <td>
                        <table class="table-inner two-col">
                            <tr>
                                <td class="td-head">RECEIVER INFORMATION</td>
                            </tr>
                            <tr>
                                <td>NAME<span style="text-align:center; margin-left:5px;border-bottom: 1px solid #000;">{{ $invoice->receiver_name ?? '' }}</span></td>
                            </tr>               
                            <tr>
                                 <td colspan="2">ADDRESS<span style="text-align:center; margin-left:5px;border-bottom: 1px solid #000;">{{ $invoice->receiver_address ?? '' }}</span></td>
                            </tr>
                            <tr>
                                <td>PROVINCE <span style="text-align:center; margin-left:5px;border-bottom: 1px solid #000;">{{ $invoice->receiver_province ?? '' }}</span></td>
                                <td>CITY:<span style="text-align:center; margin-left:5px;border-bottom: 1px solid #000;">{{ $invoice->receiver_city ?? '' }}</span></td>
                            </tr>
                            <tr>
                                <td>BARANGAY<span style="text-align:center; margin-left:5px;border-bottom: 1px solid #000;">{{ $invoice->receiver_barangay ?? '' }}</span></td>
                                <td>POSTALCODE<span class="line">{{ $invoice->receiver_postalcode ?? '' }}</span></td>
                            </tr>
                            <tr>
                                <td>EMAIL<span class="line">{{ $invoice->receiver_email ?? '' }}</span></td>
                                <td>PHONE <span class="line">{{ $invoice->receiver_mobile_no ?? '' }}</span></td>
                            </tr>
                        </table>
                    </td>
                </tr>
            </table>

            <table class="table-main">
                <br>
                <span>Acknowledgement Receipt</span>
                <p style="text-align:justify; font-size:12px;">
                    This is to formally acknowledge that I have received the box/item(s) delivered by iCargoxpress
                    Delivery Inc.,
                    or picked up from our warehouse, in good condition. The package has been inspected upon delivery and
                    found
                    free of visible damage. By signing below, I confirm that the delivery was completed satisfactorily.
                </p>
            </table>
            <table class="table-main">
                <tr>
                    <td>
                        <table class="table-inner two-col">
                            <tr>
                                <td class="td-head">STATUS OF THE BOX UPON DELIVERY</td>
                            </tr>
                            <tr>
                                <td><input type="checkbox" id="sixside" name="sixside" @if (! empty($signed) && empty($signed['blank'])) checked @endif />
                                    <label for="sixside">SIX SIDE INSPECTED</label>
                                </td>
                            </tr>
                            <tr>
                                <td><input type="checkbox" id="good" name="good" @if (! empty($signed) && empty($signed['damaged']) && empty($signed['blank'])) checked @endif />
                                    <label for="good">IN GOOD CONDITION</label>
                                </td>
                            </tr>
                        </table>
                    </td>
                    <td>
                        <table class="table-inner two-col">
                            <tr>
                                <td>

                                    <textarea id="story" name="story" rows="{{ ! empty($signed['stamp']) ? 3 : 5 }}" cols="75">
REMARKS
{{ $signed['remarks'] ?? '' }}</textarea>
                                </td>

                            </tr>
                        </table>
                    </td>
                </tr>
            </table>


            <table class="table-main">
                <tr>
                    <td>
                        <table class="table-inner two-col">
                            <tr>
                                <td>DRIVER NAME<span class="line">{{ $driver->full_name ?? '' }}</span></td>
                                <td>ASSISTANT<span class="line">{{ $leadman->full_name ?? '' }}</span></td>
                            </tr>
                            <tr>
                                <td>DELIVERY DATE<span class="line">{{ $signed['date'] ?? '' }}</span></td>
                                <td>PLATE NO<span class="line">{{ $truck->plate_no ?? '' }}</span></td>
                            </tr>
                            <tr>
                                <td>TIME<span class="line">{{ $signed['time'] ?? '' }}</span></td>
                                <td>TRUCK<span class="line">{{ $signed['truck'] ?? '' }}</span></td>
                            </tr>
                            <tr>
                                <td colspan="2">SIGNATURE<span class="line">{{ $signed['staff'] ?? '' }}</span></td>
                            </tr>
                        </table>
                    </td>
                    <td>
                        <table class="table-inner two-col">
                            <tr>
                                <td colspan="2">RECIPIENT NAME<span class="line">{{ $signed['name'] ?? '' }}</span></td>

                            </tr>
                            <tr>
                                <td colspan="2">RELATIONSHIP TO SENDER <span class="line">{{ $signed['relationship'] ?? '' }}</span></td>
                            </tr>
                            <tr>
                                <td>ID TYPE<span class="line">{{ $signed['id_type'] ?? '' }}</span></td>
                                <td>ID NUMBER <span class="line">{{ $signed['id_number'] ?? '' }}</span></td>
                            </tr>
                            <tr>
                                <td colspan="2">SIGNATURE <span class="line">@if (! empty($signed['sig']))<img src="{{ $signed['sig'] }}" alt="" style="height: {{ ! empty($signed['stamp']) ? 24 : 34 }}px; vertical-align: bottom;">@endif</span></td>
                            </tr>
                        </table>
                    </td>
                </tr>
            </table>
        </div>

        {{-- secton 2 --}}
        <br>
        <div class="cut-guide"></div>
        <br>
        <div class="half">
            <table class="table-main">

                <table class="table-inner three-col">
                    <td>
                        @if($consolidator?->logo)<img class="logo-left" src="{{ public_path('storage/'.$consolidator->logo) }}" alt="logo" />@endif<br>
                        <span style="font-size:12px !important;"> {{$consolidator?->website }}<br>
                            {{ $consolidator?->email }}<br>
                           {{$consolidator?->mobile_no}}</span>
                    </td>
                    <td>
                        <img class="logo-center" src="{{ public_path('storage/logo/icargologo.png') }}"
                            alt="logo" /><br>
                        <span style="font-size:18px;font-weight:bold;">DELIVERY RECEIPT</span>{{-- Part 121: pickup stamp --}}@if (! empty($signed['stamp'])){{-- Part 121h: one line, so the signatures stay on the same page --}}<br><span style="display:inline-block;margin-top:2px;border:2px solid {{ $signed['stamp_color'] ?? '#1f8a5b' }};color:{{ $signed['stamp_color'] ?? '#1f8a5b' }};border-radius:5px;padding:0 6px;font-size:10px;font-weight:bold;white-space:nowrap;">{{ $signed['stamp'] }}@if (! empty($signed['stamp_at'])) · {{ $signed['stamp_at'] }}@endif</span>@endif
                         <br>
                       <span style="font-size:15px;font-weight:bold;">TRACKING NO.<span style="font-size:25px;font-weight:bold;text-decoration:underline"> {{$invoice->invoice}}</span></span>
                    </td>
                    <td style="font-size:12px !important" >
                         www.icargoxpress.net<br>
                        Unit D, Riverside, Tanzang Luma VI, Imus City, Cavite 4103<br>
                        046-8510819/09173142634<br>
                        inquiries@icargoxpress.com
                        <div id="barcode" class="padding:10px">{!!  DNS1D::getBarcodeHTML("$invoice->invoice", 'C39',2,40, 'black',true) !!}</div>
                    </td>
                    </tr>
                </table>

            </table>
            <table class="table-main">
                <tr>
                    <!-- First main td: split into 2 -->
                    <td>
                        <table class="table-inner two-col">
                            <tr>
                                <td class="td-head">SENDER INFORMATION</td>
                            </tr>
                        
                                <td>NAME<span style="text-align:center; margin-left:5px;border-bottom: 1px solid #000;">{{ $invoice->sender_name ?? '' }}</span></td>
                            </tr>
                            {{-- <tr>
                                <td>TRACKING NO<span class="line">{{ $invoice->invoice ?? '' }}</span></td>
                            </tr> --}}
                            <tr>
                                <td>ORIGIN<span style="text-align:center; margin-left:5px;border-bottom: 1px solid #000;">{{$consolidator?->company_name ?? '' }}</span></td>
                            </tr>
                            <tr>
                                <td>BATCH NO<span class="line">{{ $invoice->batchno ?? '' }}</span></td>
                            </tr>
                            <tr>
                                <td>BOX TYPE<span class="line">{{ $invoice->boxtype ?? '' }}</span> </td>
                            </tr>
                        </table>
                    </td>

                    <!-- Second main td: split into 2 -->
                    <td>
                        <table class="table-inner two-col">
                            <tr>
                                <td class="td-head">RECEIVER INFORMATION</td>
                            </tr>
                            <tr>
                                <td>NAME<span style="text-align:center; margin-left:5px;border-bottom: 1px solid #000;">{{ $invoice->receiver_name ?? '' }}</span></td>
                            </tr>               
                            <tr>
                                 <td colspan="2">ADDRESS<span style="text-align:center; margin-left:5px;border-bottom: 1px solid #000;">{{ $invoice->receiver_address ?? '' }}</span></td>
                            </tr>
                            <tr>
                                <td>PROVINCE <span style="text-align:center; margin-left:5px;border-bottom: 1px solid #000;">{{ $invoice->receiver_province ?? '' }}</span></td>
                                <td>CITY:<span style="text-align:center; margin-left:5px;border-bottom: 1px solid #000;">{{ $invoice->receiver_city ?? '' }}</span></td>
                            </tr>
                            <tr>
                                <td>BARANGAY<span style="text-align:center; margin-left:5px;border-bottom: 1px solid #000;">{{ $invoice->receiver_barangay ?? '' }}</span></td>
                                <td>POSTALCODE<span class="line">{{ $invoice->receiver_postalcode ?? '' }}</span></td>
                            </tr>
                            <tr>
                                <td>EMAIL<span class="line">{{ $invoice->receiver_email ?? '' }}</span></td>
                                <td>PHONE <span class="line">{{ $invoice->receiver_mobile_no ?? '' }}</span></td>
                            </tr>
                        </table>
                    </td>
                </tr>
            </table>

            <table class="table-main">
                <br>
                <span>Acknowledgement Receipt</span>
                <p style="text-align:justify; font-size:12px;">
                    This is to formally acknowledge that I have received the box/item(s) delivered by iCargoxpress
                    Delivery Inc.,
                    or picked up from our warehouse, in good condition. The package has been inspected upon delivery and
                    found
                    free of visible damage. By signing below, I confirm that the delivery was completed satisfactorily.
                </p>
            </table>
            <table class="table-main">
                <tr>
                    <td>
                        <table class="table-inner two-col">
                            <tr>
                                <td class="td-head">STATUS OF THE BOX UPON DELIVERY</td>
                            </tr>
                            <tr>
                                <td><input type="checkbox" id="sixside" name="sixside" @if (! empty($signed) && empty($signed['blank'])) checked @endif />
                                    <label for="sixside">SIX SIDE INSPECTED</label>
                                </td>
                            </tr>
                            <tr>
                                <td><input type="checkbox" id="good" name="good" @if (! empty($signed) && empty($signed['damaged']) && empty($signed['blank'])) checked @endif />
                                    <label for="good">IN GOOD CONDITION</label>
                                </td>
                            </tr>
                        </table>
                    </td>
                    <td>
                        <table class="table-inner two-col">
                            <tr>
                                <td>

                                    <textarea id="story" name="story" rows="{{ ! empty($signed['stamp']) ? 3 : 5 }}" cols="75">
REMARKS
{{ $signed['remarks'] ?? '' }}</textarea>
                                </td>

                            </tr>
                        </table>
                    </td>
                </tr>
            </table>


            <table class="table-main">
                <tr>
                    <td>
                        <table class="table-inner two-col">
                            <tr>
                                <td>DRIVER NAME<span class="line">{{ $driver->full_name ?? '' }}</span></td>
                                <td>ASSISTANT<span class="line">{{ $leadman->full_name ?? '' }}</span></td>
                            </tr>
                            <tr>
                                <td>DELIVERY DATE<span class="line">{{ $signed['date'] ?? '' }}</span></td>
                                <td>PLATE NO<span class="line">{{ $truck->plate_no ?? '' }}</span></td>
                            </tr>
                            <tr>
                                <td>TIME<span class="line">{{ $signed['time'] ?? '' }}</span></td>
                                <td>TRUCK<span class="line">{{ $signed['truck'] ?? '' }}</span></td>
                            </tr>
                            <tr>
                                <td colspan="2">SIGNATURE<span class="line">{{ $signed['staff'] ?? '' }}</span></td>
                            </tr>
                        </table>
                    </td>
                    <td>
                        <table class="table-inner two-col">
                            <tr>
                                <td colspan="2">RECIPIENT NAME<span class="line">{{ $signed['name'] ?? '' }}</span></td>

                            </tr>
                            <tr>
                                <td colspan="2">RELATIONSHIP TO SENDER <span class="line">{{ $signed['relationship'] ?? '' }}</span></td>
                            </tr>
                            <tr>
                                <td>ID TYPE<span class="line">{{ $signed['id_type'] ?? '' }}</span></td>
                                <td>ID NUMBER<span class="line">{{ $signed['id_number'] ?? '' }}</span></td>
                            </tr>
                            <tr>
                                <td colspan="2">SIGNATURE<span class="line">@if (! empty($signed['sig']))<img src="{{ $signed['sig'] }}" alt="" style="height: {{ ! empty($signed['stamp']) ? 24 : 34 }}px; vertical-align: bottom;">@endif</span></td>
                            </tr>
                        </table>
                    </td>
                </tr>
            </table>
        </div>
    </div>
</body>

</html>
DISPATCH_FILE_END_0

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan filament:optimize-clear >/dev/null 2>&1 || true   # Part 119: new pages show up
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then php artisan test --filter="CustomerPickupPart121Test|InvoicePrint|ReceiptTest" || echo "Some tests failed — send the red text for help."; else echo "  (tests skipped: the test tools are not installed here)"; fi

# Part 119: on the server, cache settings, routes, views and Filament again (faster pages). Never on a computer with the test tools.
echo "▶ Caching for speed"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then echo "  (skipped here: only on the server)"; elif [ "${NO_CACHE:-0}" = 1 ]; then echo "  (left off: see above)"; else
  if php artisan optimize >/dev/null 2>&1 && php artisan filament:optimize >/dev/null 2>&1 && php artisan route:list >/dev/null 2>&1; then echo "  ✓ settings, routes, views and Filament cached"
  else php artisan optimize:clear >/dev/null 2>&1 || true; php artisan filament:optimize-clear >/dev/null 2>&1 || true; echo "  ⚠ caching did not work, so it is left off (the system works as before)"; fi
fi

echo
echo "✓ Done. Backup: $BACKUP"
