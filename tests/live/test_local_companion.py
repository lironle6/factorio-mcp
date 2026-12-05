"""Destructive fixture checks, only for the explicitly selected disposable local server."""
import asyncio
import json
import os

import pytest

from factorio_mcp.bridge import Bridge, ModError
from factorio_mcp.rcon import RconClient

pytestmark = pytest.mark.skipif(os.environ.get('FACTORIO_LOCAL_TEST') != '1', reason='disposable local server only')


async def test_companion_engine_behaviour():
    rcon = RconClient('127.0.0.1', 27015, os.environ['FACTORIO_RCON_PASSWORD'])
    bridge = Bridge(rcon, 'engine-test')
    unit = None

    async def lua(code):
        code = code.replace('storage.companions["engine-test"].entity', f'game.get_entity_by_unit_number({unit})')
        out = await rcon.exec('/silent-command ' + code)
        assert not out.strip(), out

    async def value(expression):
        expression = expression.replace('storage.companions["engine-test"].entity', f'game.get_entity_by_unit_number({unit})')
        raw = await rcon.exec('/silent-command rcon.print(helpers.table_to_json({value=' + expression + '}))')
        return json.loads(raw)['value']

    async def job(task, expected='done'):
        queued = await bridge.enqueue(task)
        result = await bridge.wait_job(queued['task_id'], 20, poll_s=0.1)
        assert result.status == expected, result
        print(task['type'], result.detail)
        return result

    try:
        bound = await bridge.connect_and_bind(takeover=True)
        unit = bound['body']['unit_number']
        for _ in range(30):
            if await value('game.get_player("") ~= nil and game.get_player("").connected'):
                break
            await asyncio.sleep(1)
        else:
            pytest.fail('isolated test client did not connect')
        await lua('''
local s = game.surfaces["companion-test"] or game.create_surface("companion-test", {width=128,height=128})
s.request_to_generate_chunks({0,0},2); s.force_generate_chunk_requests()
for _,e in pairs(s.find_entities()) do if e.type ~= "character" then e.destroy() end end
local tiles = {}; for x=-48,48 do for y=-48,48 do tiles[#tiles+1]={name="grass-1",position={x,y}} end end
s.set_tiles(tiles)
local c=storage.companions["engine-test"].entity; c.teleport({0,0},s); c.get_main_inventory().clear()
local p=game.get_player(""); assert(p, "join the isolated test client first")
if not p.character then p.create_character() end
p.teleport({2,0},s); p.get_main_inventory().clear()

c.insert{name="iron-plate",count=20}; c.insert{name="iron-plate",quality="rare",count=7}
''')
        assert (await bridge.call('inspect_player', {'player':''}))['player'] == ''
        await job({'type':'handoff','player':'','direction':'give','items':{'iron-plate@rare':5}})
        assert (await bridge.call('inspect_player', {'player':''}))['items'] == {'iron-plate@rare':5}
        await job({'type':'handoff','player':'','direction':'take','items':{'iron-plate@rare':3}})
        assert (await bridge.call('inspect_player', {'player':''}))['items'] == {'iron-plate@rare':2}
        await lua('game.get_player("").get_main_inventory().clear(); local inv=game.get_player("").get_main_inventory(); for i=1,#inv do inv[i].set_stack{name="stone",count=100} end')
        await job({'type':'handoff','player':'','direction':'give','items':{'iron-plate':5}}, 'failed')
        assert await value('storage.companions["engine-test"].entity.get_main_inventory().get_item_count{name="iron-plate",quality="normal"}') == 20
        await lua('game.get_player("").get_main_inventory().clear(); game.get_player("").teleport({30,0})')
        queued = await bridge.enqueue({'type':'handoff','player':'','direction':'give','items':{'iron-plate':5}})
        await asyncio.sleep(0.3)
        await lua('game.get_player("").teleport({30,12})')
        assert (await bridge.wait_job(queued['task_id'],20,poll_s=0.1)).status == 'done'
        assert (await bridge.call('inspect_player', {'player':''}))['items']['iron-plate'] == 5
        await job({'type':'handoff','player':'','direction':'take','items':{'iron-plate':99}})
        assert await value('storage.companions["engine-test"].entity.get_main_inventory().get_item_count{name="iron-plate",quality="normal"}') == 20
        await lua('local inv=storage.companions["engine-test"].entity.get_main_inventory(); local slot=inv.find_empty_stack(); slot.set_stack{name="firearm-magazine",count=1}; slot.ammo=3')
        await job({'type':'handoff','player':'','direction':'give','items':{'firearm-magazine':1}})
        assert await value('game.get_player("").get_main_inventory().find_item_stack("firearm-magazine").ammo') == 3
        await job({'type':'handoff','player':'','direction':'take','items':{'firearm-magazine':1}})
        assert await value('storage.companions["engine-test"].entity.get_main_inventory().find_item_stack("firearm-magazine").ammo') == 3
        with pytest.raises(ModError, match='no live character'):
            await bridge.call('inspect_player', {'player':'missing-player'})
        await lua('game.get_player("").teleport({0,0},game.surfaces.nauvis)')
        with pytest.raises(ModError, match='different surface'):
            await bridge.call('inspect_player', {'player':''})
        print('handoffs: quality, both directions, full inventory, moving player, partial counts, invalid player/surface passed')

        queued = await bridge.enqueue({'type':'walk_to','target':{'x':-30,'y':-20}})
        await bridge.call('cancel', {'task_id':queued['task_id']})
        assert (await bridge.job(queued['task_id'])).status == 'cancelled'
        await lua('''
local c=storage.companions["engine-test"].entity; c.teleport({0,0})
c.insert{name="underground-belt",count=2}; c.insert{name="locomotive",count=1}; c.insert{name="coal",count=10}
c.insert{name="pipe",count=20}; c.insert{name="pipe-to-ground",count=2}
for x=0,20,2 do c.surface.create_entity{name="straight-rail",position={x,20},direction=4,force=c.force} end
''')
        await job({'type':'place','item':'underground-belt','position':{'x':2.5,'y':5.5},'direction':4,'underground_type':'input'})
        await job({'type':'place','item':'underground-belt','position':{'x':6.5,'y':5.5},'direction':4,'underground_type':'output'})
        report = await bridge.call('trace_belt', {'position':{'x':2.5,'y':5.5}})
        assert report, report
        await job({'type':'place','item':'locomotive','position':{'x':10,'y':20},'direction':4})
        await job({'type':'insert','target':{'x':10,'y':20},'items':{'coal':5}})
        assert await value('game.surfaces["companion-test"].find_entities_filtered{type="locomotive"}[1].get_fuel_inventory().get_item_count("coal")') == 5
        print('train placement/fueling and underground belt tracing passed')
        await lua('''
local c=storage.companions["engine-test"].entity; c.teleport({0,0})
local e=c.surface.create_entity{name="chemical-plant",position={-12,0},force=c.force}
c.force.recipes["sulfuric-acid"].enabled=true; e.set_recipe("sulfuric-acid")
e.insert_fluid{name="water",amount=100}
''')
        report = await bridge.call('inspect', {'position':{'x':-12,'y':0}})
        assert report, report
        route = await bridge.call('route_pipe', {'from':{'x':-12,'y':0,'port':'fluid'},'to':{'x':-20,'y':-8},'allow_underground':True})
        assert route, route
        print('chemical plant fluid inspection and pipe route passed', str(route)[:200])
    finally:
        await bridge.call('retire')
        await lua('local p=game.get_player(""); if p then p.teleport({0,0},game.surfaces.nauvis) end')
        rcon.close()
