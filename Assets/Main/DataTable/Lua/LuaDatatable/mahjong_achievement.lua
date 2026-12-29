local et = {} 
local data_table = 
 {
 ["index"] = {
["id"] = {1,"number"},
["key"] = {2,"string"},
["title"] = {3,"string"},
["target"] = {4,"number"},
["event"] = {5,"string"},
["sprite_id"] = {6,"number"},
["icon_path"] = {7,"string"},
},
["data"] = { 
	[1]={1,"useshuffle","Use 1 Shuffle",1,"shuffle",0,""},
	[2]={2,"matchsprite_Tile Simple Bamboo 5","Match 5 Bamboo 5",5,"match",5,"Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesSimple/Tile Simple Bamboo 5.png"},
	[3]={3,"winlevels","Win 5 Levels",5,"win",0,""},
	[4]={4,"usehint","Use 5 Hints",5,"hint",0,""},
},

}
return data_table