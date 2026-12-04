"""Official EgvoX recruitment notices: localized fixed templates, escaped HTML, deep link to the offers tab."""
from domains.official.recruitment_email import notice_copy, notice_email

CTX = {"project_code": "OP-1", "work_package_code": "WP-01", "work_package_title": "Kitchen <capture>", "role_id": "freelancer_contributor",
       "capacity_units": 10, "capacity_period": "week", "expires_at": "2026-12-11T00:00:00+00:00", "scope": "Capture footage.",
       "message": "Please <b>confirm</b>", "freelancer": {"display_name": "Ayu"}}


def test_invitation_copy_is_localized_and_branded():
    title_id, body_id = notice_copy("invited", "id", CTX)
    title_en, body_en = notice_copy("invited", "en", CTX)
    assert title_id.startswith("Official EgvoX") and "Kontributor Video" in body_id and "minggu" in body_id and "2026-12-11" in body_id
    assert "Video Contributor" in body_en and "non-binding" in body_en


def test_invitation_email_escapes_html_and_links_to_offers():
    title, body = notice_copy("invited", "id", CTX)
    msg = notice_email("free@example.test", "id", title, body, CTX, "invited")
    assert msg.subject.startswith("Official EgvoX — ")
    assert "/id/workspace?tab=offers" in msg.text and "/id/workspace?tab=offers" in msg.html
    assert "<b>confirm</b>" not in msg.html and "&lt;b&gt;confirm&lt;/b&gt;" in msg.html
    assert "Kitchen &lt;capture&gt;" in msg.html


def test_response_and_closure_copy():
    assert "Ayu" in notice_copy("accepted", "en", CTX)[1]
    _, declined = notice_copy("declined", "id", CTX, "Jadwal penuh")
    assert "Alasan: Jadwal penuh" in declined
    title, body = notice_copy("withdrawn", "en", CTX, "Scope changed")
    assert "closed" in title and "withdrawn" in body and "Scope changed" in body
    msg = notice_email("pm@example.test", "en", *notice_copy("accepted", "en", CTX), CTX, "accepted")
    assert "/workspace" in msg.text and "Please" not in msg.text
