import express from "express"
import cors from "cors"
import { prisma } from "./lib/prisma.js"
import router from "./routes/resumeRoutes.js";

const app= express();

app.use(cors());
app.use(express.json())

const health = async(req,res)=>
{
try
{
const userCount = await prisma.users.count();
res.json({ status: "ok", userCount });
}
catch(err)
{
res.status(500).json({ status: "error", message: err.message });
}
}
app.get("/health",health)

app.use('/api/resumes',router)

const PORT = process.env.PORT || 5000;

app.listen(PORT,()=>console.log(`APP RUNNING ON ${PORT}`))