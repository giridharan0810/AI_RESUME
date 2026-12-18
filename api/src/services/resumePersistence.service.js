import {prisma} from "../lib/prisma.js"

export async function savedParseResume({userId,parsed,usage,model})
{
return  prisma.$transaction(async(tx)=>
{
    const profile = await tx.career_profiles.upsert(
        {
            where :{user_id:userId},
            create:{
                user_id:userId,
                full_name:parsed.basics.fullName,
                email:parsed.basics.email,
                phone: parsed.basics.phone,
                location: parsed.basics.location,
                summary: parsed.basics.summary,
      },
      update: {
        full_name: parsed.basics.fullName,
        email: parsed.basics.email,
        phone: parsed.basics.phone,
        location: parsed.basics.location,
        summary: parsed.basics.summary,
        updated_at: new Date(),
      },

        }

    ) 
    
    const aiCall = await tx.ai_calls.create({
  data: {
    user_id: userId,
    purpose: "RESUME_PARSE",
    model,
    input_tokens: usage?.promptTokenCount ?? 0,
    output_tokens: usage?.candidatesTokenCount ?? 0,
    cost_usd: 0,
    succeeded: true,
  },
});

return {
  profileUserId: profile.user_id,
  aiCallId: aiCall.id.toString(),
};
})
}