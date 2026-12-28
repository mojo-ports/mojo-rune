from pathlib import Path
import random


ROOT = Path(__file__).parent
SEED = 424242
COUNT_PER_SCRIPT = 1000

THAI = [
    "ก", "ข", "ค", "ง", "จ", "ช", "ด", "ต", "น", "บ", "ป", "ม", "ย", "ร", "ล", "ว", "ส", "ห", "อ", "ฮ",
    "กา", "กิ", "กี", "กึ", "กื", "กุ", "กู", "เก", "แก", "โก", "ใก", "ไก",
    "ก่", "ก้", "ก๊", "ก๋", "ก์", "กํ", "กั", "กั่", "กิ่", "กี่", "กุ่", "กู้", "เก่", "แก้", "โก้",
    "เก่ง", "น้ำ", "สวัสดี", "ภาษาไทย", "ปฏิบัติ", "เกียรติ", "กรุงเทพฯ", "ผู้หญิง", "กำลัง", "ใกล้",
]
LAO = [
    "ກ", "ຂ", "ຄ", "ງ", "ຈ", "ຊ", "ດ", "ຕ", "ນ", "ບ", "ປ", "ມ", "ຢ", "ຣ", "ລ", "ວ", "ສ", "ຫ", "ອ", "ຮ",
    "ກາ", "ກິ", "ກີ", "ກຶ", "ກື", "ກຸ", "ກູ", "ເກ", "ແກ", "ໂກ", "ໃກ", "ໄກ",
    "ກ່", "ກ້", "ກ໊", "ກ໋", "ກ໌", "ກໍ", "ກັ", "ກັ່", "ກິ່", "ກີ່", "ກຸ່", "ກູ້", "ເກ່", "ແກ້", "ໂກ້",
    "ເກັ່ງ", "ນ້ຳ", "ສະບາຍດີ", "ພາສາລາວ", "ປະຕິບັດ", "ກຽດ", "ວຽງຈັນ", "ຜູ້ຍິງ", "ກຳລັງ", "ໃກ້",
]


def generate(parts: list[str], rng: random.Random) -> list[str]:
    rows = []
    for i in range(COUNT_PER_SCRIPT):
        size = 1 + i % 4
        rows.append("".join(rng.choice(parts) for _ in range(size)))
    return rows


def main() -> None:
    rng = random.Random(SEED)
    (ROOT / "thai_1k.txt").write_text("\n".join(generate(THAI, rng)) + "\n", encoding="utf-8")
    (ROOT / "lao_1k.txt").write_text("\n".join(generate(LAO, rng)) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
