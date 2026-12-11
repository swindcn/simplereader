#!/usr/bin/env python3
"""Book-specific visual briefs; varied media, shared thumbnail quality requirements."""
import json
from pathlib import Path
ROOT=Path(__file__).resolve().parents[2]
MOTIFS='''rose garden and an English Georgian house
an open letter between two contrasting garden paths
a Georgian village and a delicate embroidered glove
an old love letter beside a harbor with sailing ships
an old abbey behind a playful keyhole frame
a grand country estate seen through an elegant garden gate
a lonely manor on the moor, a candlelit window
windswept moorland and a solitary weathered farmhouse
an abandoned mansion gate and a stopped pocket watch
two contrasting skylines of London and Paris, a folded ribbon
foggy Victorian streets and a small empty wooden bowl
a winding Victorian road connecting a cottage and a city
an old loom, golden thread, a small cottage window
an English provincial town seen through a woman's window
rolling English pasture and a shepherd's crook in evening light
a field of red poppies below a chalk hill
an opera fan and a white lily in a gilded New York theater
an isolated New England farmhouse under winter snow
an open Florentine window overlooking sunlit rooftops
a sunlit Italian villa and flowering wisteria
a single scarlet thread looping across a map of foggy London
four dark shapes around a small pearl on an antique map
foggy Victorian London, amber gaslight reflected on wet cobblestones
a Victorian notebook with a pipe-shaped shadow on a desk
a distant dog silhouette on a misty moor beside an ancient manor
a half-open door with a silhouette crossing a London street
a small isolated manor at the mouth of a dark valley
a Victorian spy letter beside a sunset window
an elegant English country house with a tipped porcelain cup
a torn diplomatic envelope and a London railway clock
a golf green with a long shadow and a small French villa
a village doctor's study, a telephone receiver and a missing page
a luminous moonstone jewel in an antique setting with shadows
a spectral white dress suggested by moonlit drapery along a country lane
a small clerical hat casting a cross-shaped shadow in a village
a clerical umbrella and a tiny village reflected in a puddle
a newspaper clipping and a chess knight on a desk
a red English manor framed by dense green hedges
a red fingerprint, magnifying lens and orderly evidence papers
a grand New York mansion foyer with an empty chair
a strange time machine suggested by concentric brass rings
a giant tripod silhouette above a distant deserted city
an empty overcoat and hat floating in a snowy street
a remote tropical island with a laboratory light, no creatures
a silver moon above two explorers' tiny spacecraft
towering flowers over a tiny English village
a fractured globe and brilliant abstract sunrise
a high prehistoric plateau with a distant dinosaur silhouette
a brilliant green comet over an Edwardian town
a red Martian desert and an original futuristic palace
a red canyon with three luminous moons
a lone futuristic airship above a Martian citadel
a hollow earth cavern with a small sailing craft on a lake
geometric polygons and a sphere in an impossible flat city
a winding woodland path toward an enchanted gate
a weathered treasure map, a sailing ship and a red compass
Scottish highlands, a small sailing brig and an abandoned hat
a black arrow crossing a medieval green forest
a lone sled dog silhouette beneath northern lights
a white wolf in snow against a deep evergreen forest
a schooner struggling across a dark ocean
a desk of manuscript pages with an ocean horizon beyond
a mountain entrance and an antique expedition compass
an ancient white temple emerging from desert dunes
a Mississippi river town and a straw hat on a fence
a wooden raft beneath a starry Mississippi sky
a royal crown and a worn cap on either side of a mirror
a small island, handmade hut and sailing ship on the horizon
a hot-air balloon and a clock above a globe
a glowing subterranean sea under towering mineral caverns
a white rabbit with a pocket watch in a dream garden
a chessboard merging into a mirrored flower garden
a golden road winding toward an emerald city
a bright patchwork landscape and an emerald tower
a copper clockwork figure on a yellow road
a key beside a hidden garden gate bursting with flowers
a warm attic window above a rainy London street
a velvet ribbon and a small manor garden
a riverside boat and a cozy willow-lined riverbank
a black horse running in a sunlit green meadow
four distinct ribbons beside a cozy New England window
a golden phoenix above an ornate floating carpet
a red-haired silhouette looking toward a green farmhouse
a schoolhouse on a rural tree-lined road in evening light
a quiet college campus with autumn trees and a hat
a steam train beside three small distant figures on a platform
an ancient sandy creature suggested by curious eyes in a dune
a moonlit castle reflected in a lake with a small key
a mountain cavern with a golden thread and a distant castle
a simple original golden woodland bear beside a honey pot, no clothes or modern character design
a mountain laboratory with an electric storm and a stitched notebook
a distant Transylvanian castle beneath a crimson moon
two contrasting shadows cast by an apothecary bottle
a gilded picture frame containing a dark abstract rose
a half-open nursery door with a faint distant shadow
a candlelit Gothic manor and a half-open letter
a Hudson valley bridge beneath autumn trees and mist
a ruined medieval castle with a vast shadowed archway
a lonely house at the edge of an impossible cosmic abyss
a small distant luminous pyramid in an immense night landscape
a candlelit snowy Victorian street with a glowing shop window
a swallow and an original jeweled statue above a storybook city
a small teacup beside a sharply drawn fox-shaped shadow
a pocket watch, wrapped gift and warm New York street
a raven above an open notebook and a dark window
a small boat beyond an open window and a blue sea
a torn soldier's cap in a field with a single red leaf, no violence
a quiet redbrick New York square in falling autumn leaves
a distant sailing ship and a blank scrivener's desk
a lush green hidden valley with terraced gardens
a handwritten autobiographical page and an open sunrise horizon
an open book beside a red brick school at dawn
a veil opening onto a blue musical landscape and sunrise
a quill, spectacles and handwritten notes on a colonial desk
a simple cabin reflected in a still pond among pine trees
a terracotta circle and a black stone rectangle on ivory paper
a tree growing from an open book into abstract sunlight
a single open door with a free-flying bird, clean abstract shapes
a broken decorative chain beside a quill and an open book
a small survey ship beside tropical plants, shells and a distant coastline'''.splitlines()
STYLES=[
 ('透明水彩','delicate transparent watercolor on ivory cotton paper, airy brushwork'),
 ('装饰艺术','bold Art Deco screenprint with geometric framing, crisp ink and subtle gold'),
 ('木版画','expressive two-color woodcut with strong carved textures'),
 ('电影摄影','cinematic atmospheric photographic composition with realistic light'),
 ('剪纸拼贴','editorial cut-paper collage with visibly layered torn paper'),
 ('钢笔淡彩','precise ink line drawing with loose soft watercolor washes'),
 ('粉彩风景','soft pastel painting with broad chalky marks and luminous landscape'),
 ('现代油画','expressive literary oil painting with visible brush texture'),
 ('超现实拼贴','surreal editorial collage of antique maps and dreamlike objects'),
 ('极简象征','contemporary minimalist symbolic design with a single striking object'),
 ('套色石版画','vintage travel-poster lithograph with broad flat colors'),
 ('蓝晒','cyanotype botanical and architectural print on deep indigo paper'),
 ('炭笔','dramatic charcoal drawing on textured warm paper with one color accent'),
 ('织物刺绣','tactile embroidered illustration with elegant stitched details'),
 ('蚀刻版画','fine copperplate etching, intricate linework and limited warm accent'),
 ('纸艺浮雕','dimensional sculpted paper relief with soft natural shadows'),
 ('彩铅','rich colored-pencil illustration with tactile delicate hatching'),
 ('丝网印刷','bold contemporary silkscreen illustration, strong color blocks')]
PALETTES=['sage, blush and plum','deep teal, ochre and cream','navy, rust and ivory','charcoal, muted blue and amber','cobalt, terracotta and cream','forest green, gold and warm ivory','slate blue, lavender and pale gold','burgundy, peach and deep olive','indigo, copper and parchment','black, vermilion and off-white','petrol blue, coral and sand','indigo, white and silver','charcoal, cream and crimson','moss green, mustard and pale blue','ink black, ivory and gold','warm white, muted teal and burnt orange','leaf green, soft rose and cobalt','ultramarine, orange and cream']

def main():
 books=json.loads((ROOT/'docs/book-catalog/catalog-us-120.json').read_text())['books'];assert len(MOTIFS)==len(books)==120
 jobs=[]
 for i,b in enumerate(books):
  style,medium=STYLES[i%len(STYLES)];palette=PALETTES[i%len(PALETTES)]
  title=b['title'];author=', '.join(b['authors'])
  prompt=f'''Create one finished flat portrait 2:3 front cover for a public-domain literary ebook. Title text exactly: {title}. Author text exactly: {author}. Main visual motif: {MOTIFS[i]}. Style: {medium}. Palette: {palette}. A fresh original composition specific to this work, beautiful at bookstore thumbnail size. Large impeccably spelled title in highly legible professional typography, author clearly readable, generous safe margins. Balance illustration and typography; no extra copy, badges, logos, watermarks, physical book mockup or spine. Do not imitate an existing edition or movie actor. All figures fully clothed, no graphic violence.'''
  jobs.append({'id':b['id'],'title':title,'authors':b['authors'],'index':i,'motif':MOTIFS[i],'style':style,'prompt':prompt})
 out=ROOT/'output/book-catalog-v1.2.0/f-cover-jobs';out.mkdir(parents=True,exist_ok=True)
 (out/'jobs.json').write_text(json.dumps(jobs,ensure_ascii=False,indent=2)+'\n')
 print('Planned',len(jobs),'covers across',len(STYLES),'visual media')
if __name__=='__main__':main()
