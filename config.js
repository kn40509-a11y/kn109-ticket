// ใส่ค่าจาก Supabase > Project Settings > API (ดูขั้นตอนในคู่มือ)
// คีย์ anon / publishable เปิดเผยได้ ปลอดภัยเพราะฐานข้อมูลล็อกสิทธิ์ไว้แล้ว
// ห้ามใส่คีย์ service_role / secret เด็ดขาด
window.KN_CONFIG = {
  url: "ใส่ Project URL ตรงนี้",        // เช่น https://abcdefgh.supabase.co
  anonKey: "ใส่ anon public key ตรงนี้"  // ขึ้นต้นด้วย eyJ... หรือ sb_publishable_...
};
