local et = {}
local data_table =
 {
 ["index"] = {
["id"] = {1,"number"},
["layerId"] = {2,"string"},
["layerName"] = {3,"string"},
["layerType"] = {4,"string"},
["orderInLayer"] = {5,"number"},
["speedCoefficient"] = {6,"number"},
["useTileLoop"] = {7,"number"},
["tileSpritePaths"] = {8,"string"},
["enableScatterSpawn"] = {9,"number"},
["scatterInterval"] = {10,"string"},
["scatterMaxActive"] = {11,"number"},
["scatterOverlapCheckRadius"] = {12,"number"},
["scatterSpawnYOffset"] = {13,"number"},
["scatterRules"] = {14,"string"},
},
["data"] = {
	[6]={6,"layer_ba01f128","新视差层","parallax",0,1,1,"Assets/GUI/1.png|Assets/GUI/2.png|Assets/GUI/3.png",0,"1|2",6,150,100,""},
	[7]={7,"layer_3c3d6416","新随机散布层","parallax",10,1,0,"",1,"1|2",6,150,100,"新规则|Assets/Main/Sprites/ItemIcons/Common_icon_oil.png|1|1|1|1"},
	[8]={8,"layer_914eb45c","新随机散布层","parallax",10,0.5,0,"",1,"1|2",6,150,100,"新规则|Assets/GUI/Sprites/Icons/Colored/Media/Camera - Eye.png|1|2|1|1"},
},

}
return data_table
