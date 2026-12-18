import { prisma } from "../lib/prisma.js"
import { ParseResumeInputSchema } from "../schemas/resume.schema.js"
import { parseResumeWithGemini } from "../services/geminiParser.service.js"
import { savedParseResume } from "../services/resumePersistence.service.js"


export const parseResume = async(req,res)=>
{
    try{
        const inputResult = ParseResumeInputSchema.safeParse(req.body)
        if(!inputResult.success)
        {
            return res.status(400).json(
                {
                   status: "error", errors: inputResult.error.issues 
                }
            )
        }
        const {parsed,usage} = await parseResumeWithGemini(inputResult.data.rawText)

        const user = await prisma.users.findFirst();
        if(!user)
        {
            return res.status(404).json({
        status: "error",
        message: "No user found in users table. Insert one test user first.",
      });
        }

        const saved = await savedParseResume({userId:user.id,parsed,usage,model:"gemini-3.5-lite"})
        return res.status(201).json({
      status: "ok",
      saved,
      parsed,
      usage,
    });

        return res.status(200).json({
            status:"ok",
            parsed,usage
        })
    }
    catch(err)
    {
        console.error("issue in parse resume",err)
       return res.status(500).json({
    status: "error",
    message: err.message || "Internal server error",
  });
    }
}

