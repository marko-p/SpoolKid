# Bluetooth scales

SpoolKid reads the weight from these Bluetooth kitchen scales. Each one was added from a capture its owner sent, and checked against photos of its display.

| Scale | Shows up as | Zero | Units read | Status | Where to find it |
|---|---|---|---|---|---|
| Kitchen scale with an AiLink Bluetooth module (the one I use) | `AiLink_…` | SpoolKid asks for an empty pan once | grams | Confirmed (author's scale) | [Amazon.de](https://www.amazon.de/dp/B0GXYS4BQ1) |
| Futula Kitchen Scale 5 | `Kitchen Scale3` | the scale's Tare button | any display unit (read as grams) | Confirmed up to 5000 g ([#21](https://github.com/marko-p/SpoolKid/issues/21)) | [futula.ru](https://futula.ru/catalog/vesy/vesy-kuhonnye-futula-kitchen-scale-5-chyornye) |
| AccuWeight CK780BLE | `CK780BLE` | the scale's TARE button | grams | Confirmed ([#22](https://github.com/marko-p/SpoolKid/issues/22)) | [Amazon.de](https://www.amazon.de/dp/B07ZQ3Y35J) |
| Etekcity ESN00 Smart Nutrition Scale | `Etekcity Nutrition Scale` | the scale's T button | grams | Confirmed ([#25](https://github.com/marko-p/SpoolKid/issues/25)) | [Etekcity](https://etekcity.com/products/smart-nutrition-scale-esn00), [Amazon.com](https://www.amazon.com/dp/B07FCZSC41) |
| Etekcity ENS-C551S-SUS Choice Smart Nutrition Scale | `Etekcity Nutrition Scale` | the scale's Z/T button | grams | Next release, awaiting the owner's confirmation ([#28](https://github.com/marko-p/SpoolKid/issues/28)) | [Etekcity](https://etekcity.com/products/ens-c551s-sus-choice-smart-nutrition-scale) |
| TIMEMORE Dot (TES017) | `TIMEMORE_Dot` | the scale's tare button | grams (set the scale to g) | Next release, awaiting the owner's confirmation ([#32](https://github.com/marko-p/SpoolKid/issues/32)) | [TIMEMORE](https://www.timemore.com) |

The two Etekcity scales use the same Bluetooth name but different protocols. SpoolKid tells them apart on its own.

<p align="center">
  <img src=".github/scales/accuweight-ck780ble.jpg" width="240" alt="AccuWeight CK780BLE smart kitchen scale in its box">
  <img src=".github/scales/etekcity-esn00.jpg" width="240" alt="Etekcity ESN00 nutrition scale display showing 1665 g">
</p>
<p align="center"><sub>Photos from the owners who sent the captures for <a href="https://github.com/marko-p/SpoolKid/issues/22">#22</a> and <a href="https://github.com/marko-p/SpoolKid/issues/25">#25</a>.</sub></p>

## Setting up a scale

1. Turn the scale on and keep its display in grams (only the Futula reads any unit).
2. In SpoolKid, open **Library › Weigh Spools › Set Up a Bluetooth Scale** and pick your scale from the list.
3. Put something on the pan. SpoolKid pairs the scale when it reads its first weight, so a scale that only connects isn't paired yet.

No pairing in the iOS Bluetooth settings is needed. Some scales switch themselves off after a few idle seconds; wake yours with a weight if it drops out of the list.

## Scales SpoolKid can't read

These scales encrypt their weight with a key that stays in the maker's cloud account, so SpoolKid can't read them and won't support them.

| Scale | Shows up as | Why | Issue |
|---|---|---|---|
| Lidl SilverCrest SKWS 5 A1 | `TY` | Tuya Bluetooth: every packet is encrypted with a key from the Lidl Home cloud account | [#33](https://github.com/marko-p/SpoolKid/issues/33) |

## Your scale isn't listed?

A Bluetooth kitchen scale that doesn't appear above may still work, or may need a short capture so its protocol can be added:

1. Turn on **Help Improve SpoolKid** in the iOS Settings app (Settings › SpoolKid).
2. Tap the bug button at the top left of the Library tab, then **Bluetooth Scale**, and follow its steps. The empty pan comes first, and it matters most.
3. [Open an issue](https://github.com/marko-p/SpoolKid/issues/new) with the scale's brand and model, and attach the capture it shares.

If setup can't read a weight from your scale, it offers the same steps itself.
