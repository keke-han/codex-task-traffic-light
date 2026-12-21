import unittest
import json
from island import Model, parse

class IslandTests(unittest.TestCase):
    def setUp(self):
        self.m = Model()
        self.event("a","task_started")

    def event(self, thread, kind, turn="1"):
        self.m.feed(thread, 100, dict(type=kind, turn_id=turn))

    def state(self):
        return [r["state"] for r in self.m.snapshot()]

    def test_parallel(self):
        self.event("b","task_started")
        self.m.hook("PermissionRequest","a","x")
        self.m.hook("PermissionRequest","a","x")
        self.assertEqual(self.state(),["waiting","working"])
        self.event("b","task_complete")
        self.assertEqual(self.state(),["waiting","done"])
        self.m.hook("PostToolUse","a","x")
        self.assertEqual(self.state(),["working","done"])
        self.event("a","turn_aborted")
        self.assertEqual(self.state(),["done"])

    def test_stale_and_duplicate(self):
        self.event("a","task_started","2")
        self.event("a","task_complete","1")
        self.assertEqual(self.state(),["working"])
        self.event("a","task_complete","2")
        first = self.m.snapshot()
        self.event("a","task_complete","2")
        self.assertEqual(first,self.m.snapshot())

    def test_question(self):
        for kind,expected in [("function_call","waiting"),("function_call_output","working")]:
            _,event = parse(json.dumps(dict(type="response_item",timestamp="now",
            payload=dict(type=kind,call_id="c",name="request_user_input"))).encode())
            self.m.feed("a",101,event)
            self.assertEqual(self.state(),[expected])

    def test_delivery_is_not_an_answer(self):
        for p, expected in [
            (dict(type="function_call",name="request_user_input_async",call_id="call_a"),"waiting"),
            (dict(type="function_call_output",call_id="call_a"),"waiting"),
            (dict(type="message",role="user",content=[dict(text="<send_user_message_question_reply> call_b")]),"waiting"),
            (dict(type="message",role="user",content=[dict(text="<send_user_message_question_reply> call_a")]),"working"),
        ]:
            _, event = parse(json.dumps(dict(type="response_item",timestamp="now",payload=p)).encode())
            self.m.feed("a",101,event)
            self.assertEqual(self.state(),[expected])

    def test_no_text_guessing(self):
        _,event = parse(json.dumps(dict(type="event_msg",timestamp="now",
            payload=dict(type="task_complete",turn_id="1",last_agent_message="请确认"))).encode())
        self.assertNotIn("last_agent_message",event)
        self.m.feed("a",102,event)
        self.assertEqual(self.state(),["done"])
